import ClaudeKit
import SwiftUI

// One thread on the iPhone, what the Claudes tell each other, and what a thread needs from them.

/// What a thread waits for, with everything it takes to answer: its choices, Allow and Deny, or another try.
struct NeedCard: View {
  @Environment(AppModel.self) private var model
  var board: ProjectBoard
  var thread: ProjectThread
  /// Its name leads to its own page.
  var opens = false
  private var spot: ProjectSpot { ProjectSpot(board.id, thread.id) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if opens, !spot.isLead { NavigationLink(value: ProjectPlace.thread(spot)) { head }.buttonStyle(.plain) } else { head }
      if let a = thread.ask {
        if a.tool == nil { question(a) } else { approval(a) }
      } else if let why = thread.stopped {
        SwiftUI.Text(plainInline(why)).font(.subheadline)
        HStack(spacing: 10) {
          Button("Try again") { model.tellProject(spot, "Try again, please.", quietly: true) }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black).disabled(sending || !thread.hears)
          OpenInClaude(url: thread.url, label: "Open in Claude").buttonStyle(.bordered)
        }
      } else {
        SwiftUI.Text(plainInline(thread.note)).font(.subheadline)
        OpenInClaude(url: thread.url, label: "Answer in Claude").buttonStyle(.bordered)
      }
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    .attentionPulse(true, cornerRadius: 22)
    .animation(.snappy, value: thread.ask)
  }

  private var sending: Bool { model.toldProject.map { $0.spot == spot && $0.sending } ?? false }

  private var head: some View {
    HStack(spacing: 12) {
      ThreadCircle(thread, size: 40)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 4) {
          SwiftUI.Text(thread.stopped != nil ? "Stopped" : thread.ask?.tool != nil ? "Wants a yes or no" : "Needs you").font(.footnote.weight(.semibold)).foregroundStyle(thread.tint)
          SwiftUI.Text("·").foregroundStyle(Theme.secondary)
          Ago(date: thread.ask?.at ?? thread.stoppedAt ?? thread.at)
        }
        SwiftUI.Text(spot.isLead ? board.name : thread.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
      }
      Spacer(minLength: 0)
      if opens, !spot.isLead { SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary) }
    }
    .contentShape(Rectangle())
  }

  @ViewBuilder private func question(_ a: ProjectThread.Ask) -> some View {
    SwiftUI.Text(plainInline(a.text)).font(.title3.weight(.semibold))
    if a.late { inClaude } else {
      ForEach(Array(a.options.enumerated()), id: \.offset) { i, o in
        // The answer goes to the question it was drawn with, and never to a newer one.
        Button { model.answerThread(spot, ask: a.id, with: o, quietly: true) } label: {
          HStack {
            SwiftUI.Text(o).font(.body.weight(.medium)).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if a.best == i { SwiftUI.Text("Suggested").font(.footnote).foregroundStyle(Theme.secondary) }
          }
          .padding(.horizontal, 16).padding(.vertical, 13).background(Theme.accent.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain).disabled(sending)
      }
      .opacity(sending ? 0.5 : 1)
    }
  }

  @ViewBuilder private func approval(_ a: ProjectThread.Ask) -> some View {
    let waits = model.deciding.contains(a.id)
    SwiftUI.Text(plainInline(a.text)).font(.subheadline)
    ExactText(text: a.detail ?? "", tool: a.tool).padding(12).background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    if let gap = missing(a.detail) { SwiftUI.Text(gap).font(.footnote).foregroundStyle(.orange) }
    if a.late { inClaude } else {
      HStack(spacing: 10) {
        Button { model.decideThread(spot, ask: a.id, allow: true, quietly: true) } label: { SwiftUI.Text("Allow").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 5) }
          .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
        Button { model.decideThread(spot, ask: a.id, allow: false, quietly: true) } label: { SwiftUI.Text("Deny").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 5) }
          .buttonStyle(.bordered)
      }
      .disabled(waits)
    }
  }

  @ViewBuilder private var inClaude: some View {
    SwiftUI.Text("It takes the answer in the Claude app now.").font(.footnote).foregroundStyle(Theme.secondary)
    OpenInClaude(url: thread.url ?? board.url, label: "Open in Claude").buttonStyle(.bordered)
  }
}

/// A conversation: their words, Claude's, and what one Claude told another.
struct Story: View {
  var board: ProjectBoard
  var thread: String
  var lines: [ProjectBoard.Line]

  var body: some View {
    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
      switch l {
      case .said(let s) where s.you:
        SwiftUI.Text(s.text).font(.body).padding(.horizontal, 16).padding(.vertical, 11)
          .background(Theme.accent.opacity(0.26), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
          .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 48)
          .accessibilityLabel("You: \(s.text)")
      case .said(let s): MarkdownText(text: s.text, size: 16).textSelection(.enabled)
      case .told(let t): told(t)
      }
    }
  }

  /// Its star or circle, and what it said. A tap goes to the thread it's about.
  @ViewBuilder private func told(_ t: ProjectBoard.Told) -> some View {
    let mine = t.from == thread, other = mine ? t.to : t.from
    if let o = board.thread(other) {
      let row = VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 7) {
          ThreadCircle(o, size: 22)
          SwiftUI.Text(mine ? "Told \(name(o))" : "From \(name(o))").font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary).lineLimit(1)
          Spacer(minLength: 0)
          Ago(date: t.at)
        }
        SwiftUI.Text(plainInline(t.text)).font(.subheadline).foregroundStyle(.primary.opacity(0.9)).lineLimit(mine ? 3 : 8).multilineTextAlignment(.leading)
      }
      .padding(.leading, 12).overlay(alignment: .leading) { Capsule().fill(Theme.hairline).frame(width: 2) }
      .contentShape(Rectangle())
      if o.id == ProjectBoard.lead { row } else { NavigationLink(value: ProjectPlace.thread(ProjectSpot(board.id, o.id))) { row }.buttonStyle(.plain) }
    }
  }

  private func name(_ t: ProjectThread) -> String { t.id == ProjectBoard.lead ? board.name : t.title }
}

// MARK: One thread

struct ThreadPage: View {
  @Environment(AppModel.self) private var model
  var spot: ProjectSpot
  @State private var merging = false

  var body: some View {
    Group {
      if let b = model.board(spot.project), let t = b.thread(spot.thread) { page(b, t) } else {
        ContentUnavailableView("This thread isn't here anymore", systemImage: "bubble.left.and.exclamationmark.bubble.right", description: SwiftUI.Text("It may still be in the Claude app."))
      }
    }
    .background(Theme.background)
    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
  }

  private func page(_ b: ProjectBoard, _ t: ProjectThread) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 16) {
          ThreadCircle(t, size: 60)
          VStack(alignment: .leading, spacing: 3) {
            SwiftUI.Text(t.title).font(.title3.bold())
            HStack(spacing: 5) {
              SwiftUI.Image(systemName: t.onTheMac ? "laptopcomputer" : "cloud").accessibilityLabel(t.onTheMac ? "On your Mac" : "In the cloud")
              SwiftUI.Text("\(b.name) · \(t.state == .working && !t.steps.isEmpty ? "\(t.stepsDone) of \(t.steps.count) steps" : t.state == .needs ? "Needs you" : t.status())")
            }
            .font(.subheadline).foregroundStyle(Theme.secondary)
          }
        }
        .padding(.leading, 6)
        if t.state == .needs { NeedCard(board: b, thread: t) }
        if let p = t.pull { pull(p) }
        if !t.steps.isEmpty { steps(t) }
        Story(board: b, thread: t.id, lines: b.story(t.id))
        if !t.made.isEmpty { made(t) }
      }
      .padding(.horizontal, 20).padding(.vertical, 8)
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable { model.loadProjects(); try? await Task.sleep(for: .seconds(0.6)) }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 8) {
        if t.hears { quick(t) }
        ProjectField(spot: spot, placeholder: t.hears ? "Talk to this thread" : "Talk to it in the Claude app")
      }
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { OpenInClaude(url: t.url ?? b.url) }
      ToolbarItem(placement: .topBarTrailing) {
        if !model.settings.hiddenProjects.contains(b.id) { Button { model.openThread(spot) } label: { SwiftUI.Image(systemName: "eyeglasses") }.accessibilityLabel("Show on glasses") }
      }
    }
  }

  private func steps(_ t: ProjectThread) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(t.steps.enumerated()), id: \.offset) { _, s in
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          SwiftUI.Image(systemName: s.state == .done ? "checkmark.circle.fill" : s.state == .doing ? "circle.dotted.circle" : "circle")
            .foregroundStyle(s.state == .done ? Theme.green : s.state == .doing ? Theme.sky : Theme.secondary)
            .symbolEffect(.pulse, isActive: s.state == .doing && t.state == .working)
          SwiftUI.Text(s.state == .doing ? s.now ?? s.text : s.text).font(.subheadline).foregroundStyle(s.state == .doing ? .primary : Theme.secondary)
        }
        .accessibilityElement(children: .combine).accessibilityValue(s.state == .done ? "Done" : s.state == .doing ? "In progress" : "To do")
      }
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading).card(22)
  }

  private func pull(_ p: ProjectThread.Pull) -> some View {
    let how = [p.state == .merged ? "Merged" : p.state == .closed ? "Closed" : p.draft ? "A draft" : p.state == .landing ? "Merges when the checks pass" : nil,
               p.state == .merged || p.state == .closed ? nil : p.checks == .passed ? "Checks passed" : p.checks == .failed ? "A check failed" : p.checks == .running ? "Checks are running" : nil,
               p.files.map { $0 == 1 ? "1 file" : "\($0) files" }].compactMap { $0 }.joined(separator: " · ")
    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        SwiftUI.Image(systemName: p.state == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull").font(.title3).foregroundStyle(p.checks == .failed ? .orange : Theme.green).frame(width: 28)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(p.title.isEmpty ? "Pull request \(p.number)" : p.title).font(.body.weight(.medium))
          SwiftUI.Text([p.title.isEmpty ? nil : "#\(p.number)", how.isEmpty ? nil : how].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary)
        }
      }
      HStack(spacing: 10) {
        OpenInClaude(url: URL(string: p.url), label: "Look at it").buttonStyle(.bordered)
        if p.state == .open, !p.draft {
          Button("Merge") { merging = true }.buttonStyle(.bordered).tint(Theme.accent)
            .confirmationDialog("Merge pull request \(p.number)?", isPresented: $merging, titleVisibility: .visible) {
              Button("Yes, merge it") { model.mergeThread(spot, quietly: true) }
            } message: { SwiftUI.Text("The thread does the merging, and only when the checks pass.") }
        }
      }
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading).card(22)
  }

  private func made(_ t: ProjectThread) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Array(t.made.enumerated()), id: \.offset) { _, m in
          if let url = m.url.flatMap(URL.init(string:)) ?? t.url, url.scheme == "https" {
            Link(destination: url) { Label(m.title, systemImage: m.kind == .page ? "macwindow" : m.kind == .file ? "doc.text" : "link").chip() }.buttonStyle(.plain)
          }
        }
      }
    }
    .scrollClipDisabled()
  }

  /// The things people say to a thread all the time.
  private func quick(_ t: ProjectThread) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        if t.state == .working {
          Button { say("Do you need anything from me?") } label: { SwiftUI.Text("Do you need me?").chip() }
          Button { say("How far are you?") } label: { SwiftUI.Text("How far is it?").chip() }
          Button { model.stopThread(spot, quietly: true) } label: { SwiftUI.Text("Stop").chip() }
        }
        if t.state == .review || t.state == .idle {
          Button { say("Sum up what you did, in three sentences.") } label: { SwiftUI.Text("Sum it up").chip() }
          Button { say("That's all for this one, thanks. Mark this thread as resolved.") } label: { SwiftUI.Text("Mark resolved").chip() }
        }
      }
      .buttonStyle(.plain).padding(.horizontal, 20)
    }
  }

  private func say(_ s: String) { model.tellProject(spot, s, quietly: true) }
}

extension View {
  func chip() -> some View { font(.subheadline.weight(.medium)).lineLimit(1).padding(.horizontal, 14).padding(.vertical, 9).floating(20).contentShape(Capsule()) }
}

// MARK: What they tell each other

struct ToldPage: View {
  @Environment(AppModel.self) private var model
  var id: String

  var body: some View {
    let b = model.board(id)
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        SwiftUI.Text("What they tell each other").font(.title2.bold())
        SwiftUI.Text("\(b?.name ?? "The project") and its threads, the newest first").font(.subheadline).foregroundStyle(Theme.secondary)
        if let b {
          ForEach(Array(b.told.reversed().enumerated()), id: \.offset) { _, t in
            if let from = b.thread(t.from), let to = b.thread(t.to) {
              VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                  ThreadCircle(from, size: 30)
                  SwiftUI.Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondary)
                  ThreadCircle(to, size: 30)
                  SwiftUI.Text("\(name(from, b)) to \(name(to, b))").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
                  Spacer(minLength: 4)
                  Ago(date: t.at)
                }
                SwiftUI.Text(plainInline(t.text)).font(.subheadline)
              }
              .padding(14).frame(maxWidth: .infinity, alignment: .leading).card(22)
            }
          }
        }
      }
      .padding(.horizontal, 20).padding(.bottom, 24)
    }
    .background(Theme.background)
    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom) { if let b { ProjectField(spot: ProjectSpot(b.id), placeholder: "Talk to \(b.name)") } }
  }

  private func name(_ t: ProjectThread, _ b: ProjectBoard) -> String { t.id == ProjectBoard.lead ? b.name : t.title }
}

// MARK: What to say

/// Words for a project or for one of its threads, typed or spoken, and what became of the last ones.
struct ProjectField<Lead: View>: View {
  @Environment(AppModel.self) private var model
  var spot: ProjectSpot
  var placeholder: String
  @ViewBuilder var lead: Lead

  private var text: Binding<String> {
    let key = "project/\(spot.project)/\(spot.thread)"
    return Binding(get: { model.drafts[key] ?? "" }, set: { model.drafts[key] = $0 })
  }
  private var hears: Bool { model.thread(spot)?.hears != false }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let problem = model.projectProblem, problem.spot == spot { SwiftUI.Text(problem.text).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 14) }
      else if let line = became { SwiftUI.Text(line).font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 14).transition(.opacity) }
      if listening { hearing } else {
        HStack(spacing: 6) {
          lead
          TextField(placeholder, text: text, prompt: SwiftUI.Text(placeholder).foregroundStyle(Theme.secondary), axis: .vertical)
            .lineLimit(1...5).submitLabel(.send).onSubmit(send).sends(text, send)
          if text.wrappedValue.isEmpty, !model.deaf {
            Button { model.speakTo(spot) } label: { SwiftUI.Image(systemName: "waveform").font(.title3.weight(.semibold)).foregroundStyle(.black).frame(width: 44, height: 44).background(Theme.accent, in: Circle()) }
              .accessibilityLabel("Say it on the glasses")
          } else {
            let ready = !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button(action: send) { SwiftUI.Image(systemName: "arrow.up").font(.title3.weight(.bold)).foregroundStyle(ready ? .black : Theme.secondary).frame(width: 44, height: 44).background(ready ? Theme.accent : Theme.raised, in: Circle()) }
              .disabled(!ready).accessibilityLabel("Send")
          }
        }
        .padding(.leading, Lead.self == EmptyView.self ? 16 : 6).padding(.trailing, 4).padding(.vertical, 4)
        .floating()
        .disabled(!hears)
      }
    }
    .padding(.horizontal, 16).padding(.bottom, 8)
    .animation(.easeOut(duration: 0.2), value: became)
    .animation(.spring(duration: 0.35), value: listening)
  }

  /// The glasses are taking in words for this one.
  private var listening: Bool {
    let s = model.snapshot
    return (s.screen == .listening || s.screen == .check) && (s.draft?.intent ?? s.listenIntent).project == spot
  }

  private var hearing: some View {
    let s = model.snapshot, said = [s.draft?.words ?? "", s.screen == .check ? "" : s.partialTranscript].filter { !$0.isEmpty }.joined(separator: " ")
    return VStack(alignment: .leading, spacing: 10) {
      if s.screen == .listening { Waveform(level: s.partialTranscript.isEmpty ? 0.35 : 0.8).frame(height: 28) }
      SwiftUI.Text(said.isEmpty ? "Say it, I'm listening…" : GlassesScreens.tail(said, 240)).font(.headline).foregroundStyle(said.isEmpty ? Theme.secondary : .primary)
      HStack(spacing: 10) {
        if s.draft != nil, !said.isEmpty { Button("Send") { model.actions.draft(.send) }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black) }
        Button("Cancel") { if s.draft != nil { model.actions.draft(.cancel) } else { model.actions.back() } }.buttonStyle(.bordered)
      }
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading).floating()
  }

  /// What became of what they said last, while that's still news.
  private var became: String? {
    guard let t = model.toldProject, t.spot == spot, t.at.timeIntervalSinceNow > -120 else { return nil }
    if t.sending { return "On its way…" }
    if let h = t.answer?.headline { return h.prefix(1).uppercased() + h.dropFirst() + "." }
    if t.answer?.says != nil { return nil }
    return t.later ? "It's in the middle of something, and gets this as soon as it stops for a moment." : spot.isLead ? "It's working out who does this." : "It has your message."
  }

  private func send() {
    let words = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return }
    text.wrappedValue = ""
    model.tellProject(spot, words, quietly: true)
  }
}

extension ProjectField where Lead == EmptyView {
  init(spot: ProjectSpot, placeholder: String) { self.init(spot: spot, placeholder: placeholder) { EmptyView() } }
}
