import ClaudeKit
import SwiftUI

/// A live, phone-sized mirror of what's on the glasses display.
/// The display is additive (black is see-through), so it's drawn as light on dark glass.
struct HudMirror: View {
  var snap: GlassesSnapshot
  var act: GlassesActions
  @State private var voiceEnergy = 0.0
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 28, style: .continuous)
        .fill(Color.black)
      content
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id(screenKey)
        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97)).combined(with: .offset(y: 8)),
                                removal: .opacity))
    }
    .aspectRatio(type.isAccessibilitySize ? 0.62 : type > .xLarge ? 0.8 : 1, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Theme.hairline))
    .attentionPulse(asking, cornerRadius: 28)
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    .overlay(alignment: .topTrailing) {
      // The glasses have a gesture for this. The phone needs something to tap.
      if ![.home, .listening, .quiet].contains(snap.screen), snap.assistant?.writing != true {
        Button { act.back() } label: {
          SwiftUI.Image(systemName: "chevron.left").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
            .frame(width: 30, height: 30).background(Color.white.opacity(0.08), in: Circle()).hitTarget()
        }
        .buttonStyle(.plain).padding(8).accessibilityLabel("Back")
      }
    }
    .accessibilityElement(children: .contain).accessibilityLabel("On your glasses")
    .animation(.spring(duration: 0.45, bounce: 0.15), value: screenKey)
    .onChange(of: snap.partialTranscript) {
      // Each new word from the microphone kicks the waveform.
      voiceEnergy = 1
      withAnimation(.easeOut(duration: 0.9)) { voiceEnergy = 0.25 }
    }
  }

  var tint: Color { Theme.color(snap.mode) }

  private var screenKey: String { String(describing: snap.screen) }

  /// It's waiting for an answer.
  private var asking: Bool {
    switch snap.screen {
    case .approval, .question, .alert, .reminder, .headsUp, .projects(.ask), .projects(.moment): true
    case .plan(let id): snap.run(id)?.planned?.task.needsYou == true
    case .feedback: snap.feedback?.report.needsYou == true
    default: false
    }
  }

  @ViewBuilder private var content: some View {
    switch snap.screen {
    case .home: home
    case .more: more
    case .listening: listening
    case .chat: chat
    case .agents: agents
    case .code: code
    case .assistant: assistant
    case .wrapUp: wrapUp
    case .destinations: destinations
    case .alert: alertCard
    case .notices: noticeList
    case .failed: if let f = snap.failed { didntFinish(f) } else { noticeList }
    case .help: help
    case .reminder: reminder
    case .headsUp: headsUp
    case .quiet:
      VStack(alignment: .leading, spacing: 8) {
        SwiftUI.Text("Quiet").font(Theme.title(24)).foregroundStyle(Theme.secondary)
        SwiftUI.Text("Nothing is heard until you press the action button, or tap Talk here.").font(.footnote).foregroundStyle(Theme.secondary)
        Spacer(minLength: 0)
        hudButton("Talk", "waveform", primary: true) { act.listen(.command) }
      }
    case .micTest:
      VStack(alignment: .leading, spacing: 10) {
        header("Microphone test", active: true, trailing: snap.micTest?.way.name)
        SwiftUI.Text(snap.micTest?.title ?? "").font(Theme.title(24))
        SwiftUI.Text(snap.micTest?.detail ?? "").font(.body).foregroundStyle(Theme.secondary)
        Spacer(minLength: 0)
        hudButton("Stop", "stop.fill") { act.back() }
      }
    case .question(let id): if let r = snap.run(id) { question(r) } else { agents }
    case .run(let id), .desktop(let id), .full(.some(let id)), .ideas(let id):
      if let r = snap.run(id) { if r.detailed { job(r) } else { run(r) } } else { agents }
    // There's room for all of it here.
    case .full(nil): chat
    case .check: check
    case .starting:
      VStack(alignment: .leading, spacing: 14) {
        header("Got it", active: true, trailing: snap.sending?.project)
        SwiftUI.Text(snap.sending?.title ?? "").font(Theme.title(22)).lineLimit(3)
        SwiftUI.Text(snap.sending?.remote == true ? "Starting on Claude's servers." : "Starting \(snap.sending?.mode == .code ? "Claude Code " : "")on \(GlassesScreens.theirs(snap)).").font(.footnote).foregroundStyle(Theme.secondary)
        Spacer(minLength: 0)
        hudButton("Stop", "stop.fill") { act.stopSending() }
      }
    case .approval(let id): if let r = snap.run(id) { approval(r) } else { agents }
    case .plan(let id): if let r = snap.run(id), let p = r.planned { planned(r, p) } else { agents }
    case .feedback: if let p = snap.feedback { feedback(p) } else { home }
    case .projects(let v): projects(v)
    }
  }

  func header(_ label: String, active: Bool, trailing: String? = nil, mood: ClawdView.Mood? = nil) -> some View {
    HStack(spacing: 8) {
      ModeMark(mode: snap.mode, active: active, size: snap.mode == .chat ? 18 : 26, mood: mood)
      SwiftUI.Text(label).font(snap.mode == .code ? .system(.subheadline, design: .monospaced).weight(.semibold) : .subheadline.weight(.medium))
        .foregroundStyle(tint)
      Spacer()
      if let trailing { SwiftUI.Text(trailing).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1) }
    }
    // Clear of the back button.
    .padding(.trailing, snap.screen == .listening ? 0 : 26)
  }

  private var home: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 14) {
        StarburstView(active: snap.handsFree, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          SwiftUI.Text(snap.greeting ?? (snap.handsFree ? "“Claude, …”" : "Hi, I'm Claude")).font(Theme.title(24))
          SwiftUI.Text(snap.hint ?? snap.greetingLine ?? (snap.demo ? "Demo mode" : snap.notSetUp ? "Not set up yet" : snap.handsFree ? "Just say it" : "Press the action button to talk"))
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
      }
      if let p = snap.projects, !p.boards.isEmpty { places(p) } else {
        if let news = snap.bell.headline {
          Button { act.show(.notices) } label: {
            HStack(spacing: 10) {
              ArtView(art: Art.bell(snap.bell.count > 0 ? .needs : .news), width: 24)
              SwiftUI.Text(news).font(.subheadline.weight(.semibold)).lineLimit(1)
              Spacer(minLength: 0)
            }
            .padding(10).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
        }
        Spacer(minLength: 0)
        HStack(spacing: 10) {
          tile(.assistant, "Assistant") { if snap.assistant == nil { act.startAssistant() } else { act.show(.assistant) } }
          tile(.agents, "Agents") { act.show(.agents) }.disabled(snap.agentsOff && snap.agentRuns.isEmpty).opacity(snap.agentsOff && snap.agentRuns.isEmpty ? 0.4 : 1)
          if snap.code != nil { tile(.code, "Code") { act.show(.code) } }
        }
      }
      HStack(spacing: 10) {
        hudButton("Talk to Claude", "waveform", primary: true) { act.listen(.command) }
        if snap.visionEnabled { hudButton("Look", "eye.fill") { act.look() } }
        if snap.projects?.boards.isEmpty != false, let place = snap.place { hudButton(place, "arrow.triangle.2.circlepath") { act.nextPlace() } }
      }
    }
  }

  /// Home with Claude Projects: what needs them, their projects, and the rest behind "More", like on the glasses.
  private func places(_ p: ProjectsPanel) -> some View {
    ScrollView(showsIndicators: false) {
      VStack(spacing: 8) {
        if let n = snap.bell.needs.first { row(Art.icon(n.look), n.title, n.says, needs: true) { act.notice(.open(n.id)) } }
        ForEach(p.boards) { b in row(Art.tile(b), b.name, p.offline ? "\(snap.code?.label ?? "Your computer") is asleep" : b.inShort()) { act.show(.projects(.one(b.id))) } }
        row(Art.icon(ThreadLook(topic: .list, style: .idle)), "More", snap.assistant != nil ? "Assistant is on" : "Claude Code, assistant, agents") { act.show(.more) }
      }
    }
  }

  private var more: some View {
    VStack(alignment: .leading, spacing: 14) {
      header("More", active: false)
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        if snap.code != nil { tile(.code, "Code") { act.show(.code) } }
        tile(.assistant, "Assistant") { if snap.assistant == nil { act.startAssistant() } else { act.show(.assistant) } }
        tile(.agents, "Agents") { act.show(.agents) }.disabled(snap.agentsOff && snap.agentRuns.isEmpty).opacity(snap.agentsOff && snap.agentRuns.isEmpty ? 0.4 : 1)
      }
      if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
      HStack(spacing: 10) {
        hudButton("Talk to Claude", "waveform", primary: true) { act.listen(.command) }
        if let place = snap.place { hudButton(place, "arrow.triangle.2.circlepath") { act.nextPlace() } }
      }
    }
  }

  private func tile(_ mode: Mode, _ name: String, action: @escaping @MainActor () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 8) {
        ModeMark(mode: mode, size: 34)
        SwiftUI.Text(name).font(.caption.weight(.semibold))
      }
      .frame(maxWidth: .infinity).padding(.vertical, 12)
      .background(Theme.color(mode).opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.color(mode).opacity(0.25)))
    }
    .buttonStyle(.plain)
  }

  /// Something is waiting, without covering what's on screen.
  private func nudge() -> some View {
    let run = snap.waiting
    return Button { act.show(run.map(GlassesScreens.screen(for:)) ?? .alert) } label: {
      HStack(spacing: 10) {
        SwiftUI.Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.accent)
        VStack(alignment: .leading, spacing: 1) {
          SwiftUI.Text(run.map(GlassesScreens.label) ?? snap.alert?.headline ?? "").font(.subheadline.weight(.semibold))
          SwiftUI.Text(run?.title ?? snap.alert?.title ?? "").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        Spacer()
      }
      .padding(10).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private var listening: some View {
    if let d = snap.draft { dictating(d) } else { oneThing }
  }

  /// Something longer for Claude Code. Pausing doesn't send it.
  private func dictating(_ d: Draft) -> some View {
    let said = [d.words, snap.partialTranscript].filter { !$0.isEmpty }.joined(separator: " ")
    return VStack(alignment: .leading, spacing: 12) {
      header(snap.goesOut ? "Sending…" : "Listening · take your time", active: true)
      ScrollView(showsIndicators: false) {
        SwiftUI.Text(said.isEmpty ? d.intent.prompt : said).font(said.count > 90 ? .body : Theme.title(22)).frame(maxWidth: .infinity, alignment: .leading)
      }
      .defaultScrollAnchor(.bottom)
      Waveform(level: max(voiceEnergy, snap.partialTranscript.isEmpty ? 0.3 : 0.45), tint: tint).frame(height: 30)
      SwiftUI.Text("Pausing won't send it. Say “send it”, or tap Send.").font(.footnote).foregroundStyle(Theme.secondary)
      HStack(spacing: 10) {
        if !said.isEmpty {
          hudButton("Send", "checkmark", primary: true) { act.draft(.send) }
          hudButton("Start over", "arrow.counterclockwise") { act.draft(.startOver) }
        }
        hudButton("Cancel", "xmark") { act.draft(.cancel) }
      }
    }
  }

  @ViewBuilder private var check: some View {
    if let d = snap.draft {
      VStack(alignment: .leading, spacing: 12) {
        header("Before I send it", active: d.reading, trailing: d.project)
        if let title = d.title { SwiftUI.Text(title).font(Theme.title(22)) }
        ScrollView(showsIndicators: false) {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(d.steps.enumerated()), id: \.offset) { n, step in SwiftUI.Text("\(n + 1). \(step)").font(.callout) }
            SwiftUI.Text("“\(d.words)”").font(d.title == nil ? .callout : .footnote).foregroundStyle(d.title == nil ? .white : Theme.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack(spacing: 10) {
          hudButton("Send", "checkmark", primary: true) { act.draft(.send) }
          hudButton("Add more", "waveform") { act.draft(.more) }
          hudButton("Cancel", "xmark") { act.draft(.cancel) }
        }
      }
    }
  }

  private var oneThing: some View {
    VStack(alignment: .leading, spacing: 14) {
      header(snap.goesOut ? "Sending…" : "Listening", active: true, trailing: snap.mode == .code ? snap.code?.label : nil)
      HStack(alignment: .top, spacing: 14) {
        if snap.listenIntent == .look, let photo = snap.photo {
          SwiftUI.Image(uiImage: photo).resizable().scaledToFill()
            .frame(width: 110, height: 110).clipShape(RoundedRectangle(cornerRadius: 14))
        }
        VStack(alignment: .leading, spacing: 8) {
          if case .answer(let id, _) = snap.listenIntent, let q = snap.run(id)?.feed.question {
            SwiftUI.Text(q.text).font(.footnote).foregroundStyle(Theme.secondary)
            if !q.options.isEmpty { SwiftUI.Text(q.options.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary) }
          } else if let q = snap.listenIntent.planned.flatMap(snap.run)?.planned?.task.question?.asked {
            SwiftUI.Text(q.text).font(.footnote).foregroundStyle(Theme.secondary)
            if !q.options.isEmpty { SwiftUI.Text(q.options.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary) }
          } else if snap.listenIntent.feedback != nil, let q = snap.feedback?.report.question, q.answer == nil {
            SwiftUI.Text(q.text).font(.footnote).foregroundStyle(Theme.secondary)
            if !q.options.isEmpty { SwiftUI.Text(q.options.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary) }
          } else if case .answerThread(let spot, _, let ask, let asks) = snap.listenIntent {
            let a = snap.projects?.boards.thread(spot)?.ask
            SwiftUI.Text(plainInline(asks)).font(.footnote).foregroundStyle(Theme.secondary)
            if let a, a.id == ask, !a.options.isEmpty { SwiftUI.Text(a.options.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary) }
          } else if snap.listenIntent != .command { SwiftUI.Text(snap.listenIntent.prompt).font(.footnote).foregroundStyle(Theme.secondary) }
          SwiftUI.Text(snap.partialTranscript.isEmpty ? "I'm listening…" : "“\(GlassesScreens.tail(snap.partialTranscript, 140))”")
            .font(Theme.title(22))
        }
      }
      Spacer(minLength: 0)
      Waveform(level: max(voiceEnergy, snap.partialTranscript.isEmpty ? 0.3 : 0.45), tint: tint).frame(height: 30)
      HStack(spacing: 10) {
        if !snap.partialTranscript.isEmpty { hudButton("Send", "checkmark", primary: true) { act.draft(.send) } }
        hudButton("Cancel", "xmark") { act.back() }
      }
    }
  }

  private var help: some View {
    VStack(alignment: .leading, spacing: 12) {
      header(snap.handsFree ? "Say “Claude,” then…" : "Press the action button, then say…", active: false)
      ForEach(GlassesScreens.helpLines(snap).map(\.1), id: \.self) { SwiftUI.Text($0).font(.callout.weight(.medium)) }
      Spacer(minLength: 0)
      hudButton("Talk", "waveform", primary: true) { act.listen(.command) }
    }
  }

  private var reminder: some View {
    VStack(alignment: .leading, spacing: 14) {
      header(snap.ringing?.isTimer == true ? "Timer" : "Reminder", active: true, trailing: snap.ringing?.at.formatted(date: .omitted, time: .shortened))
      SwiftUI.Text(snap.ringing?.title ?? "").font(Theme.title(26))
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        hudButton("Done", "checkmark", primary: true) { act.reminder(false) }
        hudButton("10 more minutes", "clock") { act.reminder(true) }
      }
    }
  }

  // MARK: Assistant

  @ViewBuilder private var headsUp: some View {
    if let h = snap.headsUp {
      VStack(alignment: .leading, spacing: 12) {
        header(h.title, active: true, trailing: h.start.formatted(date: .omitted, time: .shortened))
        SwiftUI.Text("Before you see \(h.with)").font(Theme.title(24))
        ForEach(h.lines.prefix(3), id: \.self) { line("circle.fill", $0) }
        Spacer(minLength: 0)
        HStack(spacing: 10) {
          hudButton("Got it", "checkmark", primary: true) { act.back() }
          if let o = snap.offer { hudButton(o.yes, "note.text") { act.offer(true) } }
        }
      }
    } else { home }
  }

  @ViewBuilder private var assistant: some View {
    if let p = snap.assistant, p.checkingIn || p.confirmingWrap {
      let why = GlassesScreens.paused(p)
      VStack(alignment: .leading, spacing: 14) {
        header(p.checkingIn ? "Paused" : "Assistant", active: false, trailing: "\(p.minutes) min")
        SwiftUI.Text(p.checkingIn ? why.title : "Wrap up now?").font(Theme.title(26))
        SwiftUI.Text(p.checkingIn ? why.detail : "I'll stop listening and write your notes.").foregroundStyle(Theme.secondary)
        Spacer(minLength: 0)
        HStack(spacing: 10) {
          hudButton(p.checkingIn && p.pause == .asked ? "Resume" : "Keep going", "checkmark", primary: true) { act.keepGoing() }
          hudButton("Wrap up", "note.text") { act.wrapUp(nil) }
        }
      }
    } else { board }
  }

  private var board: some View {
    let p = snap.assistant ?? AssistantPanel()
    let b = p.board
    return VStack(alignment: .leading, spacing: 11) {
      header(p.thinking ? "Thinking along" : "Listening", active: p.thinking, trailing: "\(p.minutes) min")
      SwiftUI.Text(b.now.isEmpty ? (b.title.isEmpty ? "I'm with you. Just talk." : b.title) : b.now).font(Theme.title(21)).contentTransition(.opacity)
      ForEach(b.decisions.suffix(1), id: \.self) { line("checkmark.circle.fill", $0) }
      ForEach(Array(b.todos.suffix(2).enumerated()), id: \.offset) { _, t in line("arrow.right.circle", t.owner.isEmpty ? t.text : "\(t.owner): \(t.text)") }
      if b.suggestion.isEmpty { ForEach(b.points.prefix(3), id: \.self) { line("circle.fill", $0) } }
      if snap.waiting != nil || snap.alert?.kind == .approval || snap.alert?.kind == .question {
        nudge()
      } else if !b.suggestion.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          SwiftUI.Text("YOU COULD SAY").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(tint)
          SwiftUI.Text(b.suggestion).font(.callout.weight(.medium))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .transition(.scale(scale: 0.95).combined(with: .opacity))
      }
      Spacer(minLength: 0)
      if let problem = p.problem {
        SwiftUI.Text(problem).font(.caption).foregroundStyle(.orange)
      } else if !p.hearing.isEmpty {
        SwiftUI.Text("“\(p.hearing)”").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
      }
      HStack(spacing: 10) {
        hudButton("Wrap up", "checkmark", primary: true) { act.askToWrapUp() }
        if snap.visionEnabled { hudButton("Capture", "camera.fill") { act.capture() } }
      }
    }
    .animation(.spring(duration: 0.45), value: b)
  }

  private func line(_ icon: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      SwiftUI.Image(systemName: icon).font(.caption2).foregroundStyle(tint).frame(width: 16)
      SwiftUI.Text(text).font(.subheadline)
    }
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }

  private var wrapUp: some View {
    let p = snap.assistant ?? AssistantPanel()
    return VStack(alignment: .leading, spacing: 12) {
      header(p.writing ? "Writing it up" : p.problem == nil ? "Saved to your notes" : p.result == nil ? "Not written yet" : "Not saved", active: p.writing)
      SwiftUI.Text(p.board.title.isEmpty ? "Notes" : p.board.title).font(Theme.title(21))
      if let problem = p.problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      ScrollView(showsIndicators: false) {
        MarkdownText(text: p.result ?? "", size: 14).frame(maxWidth: .infinity, alignment: .leading)
      }
      if !p.writing {
        if p.result != nil, let o = snap.offer { SwiftUI.Text(o.text).font(.subheadline.weight(.medium)) }
        else if p.remembered > 0 { SwiftUI.Text("Remembered \(p.remembered) thing\(p.remembered == 1 ? "" : "s") from this.").font(.caption).foregroundStyle(Theme.secondary) }
        HStack(spacing: 8) {
          if p.result == nil {
            hudButton("Try again", "arrow.clockwise", primary: true) { act.wrapUp(nil) }
            hudButton("Save as is", "tray.and.arrow.down") { act.saveAsIs() }
          } else if let o = snap.offer {
            hudButton(o.yes, "bell.fill", primary: true) { act.offer(true) }
            hudButton("No thanks", "xmark") { act.offer(false) }
          } else {
            hudButton("Done", "checkmark", primary: true) { act.show(.home) }
            ForEach(p.handoffs, id: \.self) { h in
              hudButton(GlassesScreens.name(h), h == .slides ? "rectangle.on.rectangle" : "doc.text") { act.wrapUp(h) }
            }
          }
        }
      }
    }
  }

  private var chat: some View {
    let feed = snap.chat
    return VStack(alignment: .leading, spacing: 12) {
      header(feed.phaseLabel, active: feed.isBusy, trailing: snap.demo ? "DEMO" : nil)
      if let prompt = snap.prompt {
        SwiftUI.Text("“\(prompt)”").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
      }
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 12) {
          if let error = feed.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            if snap.canRetry { hudButton("Try again", "arrow.clockwise", primary: true) { act.retry() } }
          } else if feed.text.isEmpty {
            if let photo = snap.photo {
              SwiftUI.Image(uiImage: photo).resizable().scaledToFill()
                .frame(height: 120).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            if !feed.thinking.isEmpty {
              SwiftUI.Text(feed.thinking).font(.callout.italic()).foregroundStyle(Theme.secondary).lineLimit(4)
                .shimmer(feed.isBusy)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.3), value: feed.thinking)
            }
            if let step = feed.steps.last {
              StepRow(step: step).transition(.move(edge: .leading).combined(with: .opacity))
            }
          } else {
            StreamingText(text: feed.text, writing: feed.phase == .writing && !feed.done, size: 16)
            if !feed.sources.isEmpty {
              SwiftUI.Text(feed.sources.prefix(3).map(\.domain).joined(separator: " · "))
                .font(.caption).foregroundStyle(Theme.secondary)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
      if feed.isBusy { hudButton("Stop", "stop.fill") { act.stopChat() } }
    }
  }

  private var agents: some View {
    let pages = GlassesScreens.jobPages(snap), at = min(snap.page, max(pages.count - 1, 0))
    return VStack(alignment: .leading, spacing: 12) {
      header("Agents", active: snap.agentRuns.contains { $0.feed.isBusy },
             trailing: GlassesScreens.tally(snap.agentRuns).map { $0 + (pages.count > 1 ? " · \(at + 1)/\(pages.count)" : "") })
      if snap.agentRuns.isEmpty {
        HStack(spacing: 14) {
          ClawdView(mood: .sleepy, size: 48)
          SwiftUI.Text("Hand off a job and keep going.").foregroundStyle(Theme.secondary)
        }
      }
      if pages.indices.contains(at) { ForEach(pages[at]) { runRow($0) } }
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        hudButton("New task", "wand.and.stars", primary: true) { act.listen(.agentTask) }
        if at < pages.count - 1 { hudButton("More", "arrow.right") { act.page(1) } }
      }
    }
  }

  private func runRow(_ r: RunSummary) -> some View {
    Button { GlassesScreens.open(r, act) } label: {
      HStack(spacing: 10) {
        ModeMark(mode: r.mode, active: r.feed.isBusy, size: 26, mood: r.feed.mood)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          SwiftUI.Text(GlassesScreens.inShort(r, snap))
            .font(.caption).foregroundStyle(r.feed.needsYou ? Theme.accent : Theme.secondary).lineLimit(1)
        }
        Spacer()
        if r.fresh { SwiftUI.Text("New").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
      }
      .padding(10)
      .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
  }

  private var code: some View {
    let pages = GlassesScreens.boardPages(snap), at = min(snap.page, max(pages.count - 1, 0))
    return VStack(alignment: .leading, spacing: 10) {
      header(GlassesScreens.tally(GlassesScreens.board(snap)) ?? "Code", active: snap.codeRuns.contains { $0.feed.isBusy },
             trailing: pages.count > 1 ? "\(at + 1)/\(pages.count)" : snap.code.map { "\($0.offline ? "○" : "●") \($0.label)" })
      if snap.code?.offline == true {
        SwiftUI.Text("\(snap.code?.label ?? "Your computer") isn't answering").font(Theme.title(20))
        SwiftUI.Text((snap.code?.targets.count ?? 0) > 1 ? "It may be asleep. Send code somewhere else for now?" : "It may be asleep. I'll keep looking for it.")
          .font(.footnote).foregroundStyle(Theme.secondary)
      } else if pages.isEmpty {
        PromptLine(text: "name the project and what to fix", cursor: true).foregroundStyle(Theme.secondary)
      }
      if pages.indices.contains(at) {
        ForEach(pages[at].prefix(snap.code?.offline == true ? 2 : 5)) { row in
          Button { act.openSession(row.id) } label: {
            HStack(spacing: 10) {
              SwiftUI.Image(systemName: symbol(row)).foregroundStyle(row.state == .needs || row.state == .working ? tint : Theme.secondary).frame(width: 26)
              VStack(alignment: .leading, spacing: 1) {
                SwiftUI.Text(row.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                SwiftUI.Text(row.detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
              }
              Spacer()
            }
            .padding(8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
        }
      }
      Spacer(minLength: 0)
      if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
      HStack(spacing: 10) {
        if snap.code?.offline != true { hudButton("New task", "terminal", primary: true) { act.listen(.codeTask) } }
        if at < pages.count - 1 {
          hudButton("More", "arrow.right") { act.page(1) }
        } else if (snap.code?.targets.count ?? 0) > 1 {
          hudButton("Switch", "arrow.triangle.2.circlepath", primary: snap.code?.offline == true) { act.show(.destinations) }
        }
      }
    }
  }

  private func symbol(_ row: CodeRow) -> String {
    switch row.state {
    case .done where row.cut: "xmark.circle"
    case _ where row.queued: "clock"
    case .needs: "exclamationmark.triangle.fill"
    case .working: "arrow.triangle.2.circlepath"
    case .done: "checkmark.circle.fill"
    case .earlier: "clock"
    }
  }

  // MARK: A task's plan

  private func planned(_ r: RunSummary, _ p: PlanPanel) -> some View {
    let t = p.task, plan: (PlanPress) -> Void = { act.plan(t.id, $0) }
    return VStack(alignment: .leading, spacing: 12) {
      header(p.label, active: t.isThinking, trailing: t.project)
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 10) { PlanBody(panel: p, press: plan) }.frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
      if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
      HStack(spacing: 10) {
        if t.question != nil {
          hudButton("Say it", "waveform", primary: true) { act.listen(.plan(t.id)) }
          hudButton("Skip", "arrow.right") { act.plan(t.id, .answer("", to: t.question?.asked.text ?? "")) }
        } else if t.stage == .ready {
          if t.plan == nil { hudButton("Try again", "arrow.clockwise", primary: true) { act.plan(t.id, .retry) } }
          ForEach(p.spots.prefix(2)) { s in
            hudButton(GlassesScreens.goLabel(s, alone: t.plan != nil && s == p.spots.first), PlanBody.symbol(s), primary: t.plan != nil && s == p.spots.first) { act.plan(t.id, .go(s, turn: t.turn)) }
          }
          hudButton("Change", "pencil") { act.listen(.plan(t.id)) }
        } else { hudButton(p.waits ? "Remove" : "Cancel", "xmark") { act.plan(t.id, .drop) } }
      }
    }
  }

  // MARK: A bug or an idea

  private func feedback(_ p: FeedbackPanel) -> some View {
    let r = p.report, does: (FeedbackPress) -> Void = { act.feedback(r.id, $0) }
    return VStack(alignment: .leading, spacing: 12) {
      header(p.isSettled ? r.name : r.stage == .ready ? "Goes on GitHub" : r.isWriting ? "Writing it up" : r.name, active: r.isWriting)
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 10) {
          if p.isSettled {
            SwiftUI.Text(p.outcome.0).font(Theme.title(22))
            SwiftUI.Text(p.outcome.1).font(.footnote).foregroundStyle(Theme.secondary)
            if let back = p.back {
              SwiftUI.Text("Continue?").font(Theme.title(22)).padding(.top, 6)
              SwiftUI.Text("Back to \(back)").font(.footnote).foregroundStyle(Theme.secondary)
            }
          } else {
            switch r.stage {
            case .sorting:
              SwiftUI.Text("Is this about the glasses app?").font(Theme.title(22))
              SwiftUI.Text("“\(r.said.first ?? "")”").font(.subheadline).foregroundStyle(Theme.secondary)
            case .telling: SwiftUI.Text(r.opening).font(Theme.title(22))
            case .asking:
              SwiftUI.Text(r.question?.text ?? "").font(.headline)
              ForEach(r.question?.options ?? [], id: \.self) { o in
                Button { does(.answer(o, to: r.question?.text ?? "")) } label: {
                  SwiftUI.Text(o).font(.subheadline.weight(.semibold)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
              }
            case .ready:
              if let t = r.text { FeedbackBody(text: t) }
              SwiftUI.Text("Anyone can read it there. Nothing else goes out.").font(.footnote).foregroundStyle(Theme.secondary)
            default:
              SwiftUI.Text("“\(r.changes.last ?? r.said.last ?? "")”").font(Theme.title(20))
              SwiftUI.Text("Leaving out what's private. You read it before anything goes out.").font(.footnote).foregroundStyle(Theme.secondary)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
      if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
      HStack(spacing: 10) {
        if p.isSettled {
          if p.back != nil { hudButton("Continue", "arrow.right", primary: true) { does(.goOn) } }
          hudButton("Home", "house", primary: p.back == nil) { does(.leave) }
        } else {
          switch r.stage {
          case .sorting:
            hudButton("Yes", "checkmark", primary: true) { does(.about(app: true)) }
            hudButton("No, my work", "arrow.right") { does(.about(app: false)) }
          case .telling:
            hudButton("Say it", "waveform", primary: true) { does(.say) }
            hudButton("Cancel", "xmark") { does(.drop) }
          case .asking:
            hudButton("Say it", "waveform", primary: true) { does(.say) }
            hudButton("Skip", "arrow.right") { does(.skip) }
          case .ready:
            hudButton("Log it", "checkmark", primary: true) { does(.log(turn: r.turn)) }
            hudButton("Change", "pencil") { does(.say) }
            hudButton("Later", "clock") { does(.later) }
          default:
            hudButton("Go on meanwhile", "arrow.right", primary: true) { does(.later) }
            hudButton("Cancel", "xmark") { does(.drop) }
          }
        }
      }
    }
  }

  private var destinations: some View {
    VStack(alignment: .leading, spacing: 10) {
      header("Code", active: false)
      SwiftUI.Text("Send code to").font(Theme.title(21))
      ForEach(snap.code?.targets ?? []) { t in
        Button { act.useTarget(t.id) } label: {
          HStack(spacing: 10) {
            if let picture = GlassesScreens.picture(t.kind) { SwiftUI.Image(uiImage: picture).resizable().scaledToFit().frame(width: 30, height: 30) }
            VStack(alignment: .leading, spacing: 1) {
              SwiftUI.Text(t.name).font(.subheadline.weight(.semibold))
              SwiftUI.Text(t.detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if t.active { SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(tint).accessibilityLabel("In use") }
          }
          .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
      }
      Spacer(minLength: 0)
    }
  }

  @ViewBuilder private var alertCard: some View {
    if let a = snap.alert {
      VStack(alignment: .leading, spacing: 12) {
        header(a.headline, active: true, trailing: a.project)
        SwiftUI.Text(a.kind == .approval ? fullAction(approvalAction((a.tool ?? "bash").lowercased()), tool: a.tool) : a.title).font(Theme.title(20)).lineLimit(2)
        if a.kind == .approval {
          SwiftUI.Text(a.title).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
          exact(a.text, a.tool)
          if let gap = missing(a.text) { SwiftUI.Text(gap).font(.footnote).foregroundStyle(.orange) }
        } else {
          PromptLine(text: a.text)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
          Spacer(minLength: 0)
        }
        if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
        HStack(spacing: 10) {
          if a.kind == .approval {
            hudButton("Allow", "checkmark", primary: true) { act.alert(a.id, true) }
            hudButton("Deny", "xmark") { act.alert(a.id, false) }
          } else {
            hudButton(a.kind == .finished ? "Follow up" : "Answer", "waveform", primary: true) { act.alert(a.id, nil) }
          }
          hudButton("Later", "clock") { act.later() }
        }
      }
    } else { home }
  }

  @ViewBuilder private func question(_ r: RunSummary) -> some View {
    if let q = r.feed.question {
      VStack(alignment: .leading, spacing: 12) {
        header(r.title, active: true, mood: .asking)
        SwiftUI.Text(q.text).font(Theme.title(20))
        ForEach(q.options.prefix(4), id: \.self) { o in
          Button { act.answer(r.id, q.id, o) } label: {
            SwiftUI.Text(o).font(.subheadline.weight(.semibold)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
              .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
        }
        Spacer(minLength: 0)
        hudButton("Say it", "waveform", primary: true) { act.listen(.answer(runId: r.id, questionId: q.id)) }
      }
    } else { run(r) }
  }

  /// A job of Claude Code, with everything the glasses show on several screens.
  private func job(_ r: RunSummary) -> some View {
    let feed = r.feed, state = r.state(at: snap.now), can = GlassesScreens.can(r, snap), over = state == .done
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ModeMark(mode: .code, active: feed.isBusy, size: 24, mood: feed.mood)
        SwiftUI.Text(GlassesScreens.name(r)).font(.subheadline.weight(.medium)).foregroundStyle(tint).lineLimit(1)
        Spacer()
        TimelineView(.periodic(from: .now, by: 1)) { now in
          SwiftUI.Text(feed.lasted(until: now.date).map(stopwatch) ?? "").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
        }
        .padding(.trailing, 26)
      }
      PromptLine(text: GlassesScreens.asked(r))
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 8) {
          if over {
            if !feed.answer.isEmpty { MarkdownText(text: feed.answer, size: 15) }
            if let error = feed.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange) }
          } else {
            if state == .lost { Label("I can't reach \(GlassesScreens.theirs(snap)). I'll keep trying.", systemImage: "wifi.exclamationmark").font(.subheadline).foregroundStyle(.orange) }
            ForEach(Array(feed.plan.enumerated()), id: \.offset) { n, item in
              let on = n == feed.planAt && item.state != .done
              Label(on ? item.now ?? item.text : item.text, systemImage: item.state == .done ? "checkmark.circle.fill" : on ? "arrow.right.circle" : "circle")
                .font(on ? .subheadline.weight(.semibold) : .subheadline).foregroundStyle(on ? .white : Theme.secondary)
            }
            ForEach(feed.steps.suffix(feed.plan.isEmpty ? 5 : 1)) {
              StepRow(step: $0).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if feed.current == nil { SwiftUI.Text(feed.phase == .writing ? "Writing the answer" : feed.phaseLabel).font(.subheadline).foregroundStyle(Theme.secondary) }
          }
          if let note = snap.hint ?? feed.note { SwiftUI.Text(note).font(.caption).foregroundStyle(Theme.secondary) }
          if over, can {
            ForEach(feed.ideas.prefix(3), id: \.self) { idea in
              Button { act.idea(r.id, idea) } label: {
                SwiftUI.Text(idea).font(.subheadline.weight(.semibold)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                  .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
              }
              .buttonStyle(.plain)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(duration: 0.4), value: feed.steps.count)
      }
      HStack(spacing: 10) {
        if state == .lost { hudButton("Try again", "arrow.triangle.2.circlepath", primary: true) { act.reach(r.id) } }
        if over, can { hudButton("Say it", "waveform", primary: true) { act.listen(.followUp(runId: r.id)) } }
        if feed.isBusy, GlassesScreens.row(r, snap)?.watchOnly != true { hudButton("Stop", "stop.fill") { act.stopRun(r.id) } }
      }
    }
  }

  private func run(_ r: RunSummary) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ModeMark(mode: r.mode, active: r.feed.isBusy, size: 24, mood: r.feed.mood)
        SwiftUI.Text(r.feed.phaseLabel).font(.subheadline.weight(.medium)).foregroundStyle(tint)
        Spacer()
      }
      SwiftUI.Text(r.title).font(Theme.title(20)).lineLimit(2)
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 8) {
          if !r.feed.text.isEmpty { MarkdownText(text: r.feed.text, size: 15) }
          if let error = r.feed.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange) }
          ForEach(r.feed.steps.suffix(r.feed.done ? 0 : r.feed.text.isEmpty ? 4 : 2)) {
            StepRow(step: $0).transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(duration: 0.4), value: r.feed.steps.count)
      }
    }
  }

  private func approval(_ r: RunSummary) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if let a = r.feed.approval {
        HStack(spacing: 12) {
          ModeMark(mode: r.mode, active: true, size: 44, mood: .asking)
          VStack(alignment: .leading, spacing: 2) {
            SwiftUI.Text(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
            SwiftUI.Text(a.action).font(Theme.title(20))
            if let step = toolStep(a.tool) { SwiftUI.Text(step).font(.subheadline).foregroundStyle(Theme.secondary) }
          }
        }
        SwiftUI.Text(r.title).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        if let code = a.code { exact(code, a.tool) } else { Spacer(minLength: 0) }
        if let gap = missing(a.code) { SwiftUI.Text(gap).font(.footnote).foregroundStyle(.orange) }
        if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
        HStack(spacing: 10) {
          hudButton("Allow", "checkmark", primary: true) { act.decide(r.id, a.id, true) }
          hudButton("Deny", "xmark") { act.decide(r.id, a.id, false) }
          hudButton("Later", "clock") { act.later() }
        }
      }
    }
  }

  /// All of what's being approved. There's room to scroll here, so nothing is on another page.
  private func exact(_ code: String, _ tool: String?) -> some View {
    ScrollView {
      CodeText(code: code, lang: codeLang(tool: tool), size: 15).padding(12)
    }
    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
  }

  func hudButton(_ title: String, _ icon: String, primary: Bool = false, action: @escaping @MainActor () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: icon)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .foregroundStyle(primary ? .black : .white)
        .background(primary ? AnyShapeStyle(tint) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
        .frame(minHeight: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// A line at a terminal prompt: `> fix the intro stutter█`
struct PromptLine: View {
  var text: String
  var cursor = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      SwiftUI.Text(">").foregroundStyle(Theme.green)
      SwiftUI.Text(text).lineLimit(4)
      if cursor {
        TimelineView(.periodic(from: .now, by: 0.53)) { ctx in
          Rectangle().fill(Theme.green).frame(width: 8, height: 15)
            .opacity(reduceMotion || Int(ctx.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0 ? 1 : 0)
        }
      }
    }
    .font(.system(.subheadline, design: .monospaced))
  }
}

struct StepRow: View {
  var step: Step
  var body: some View {
    HStack(spacing: 8) {
      Group {
        switch step.status {
        case .running: ProgressView().controlSize(.mini).tint(Theme.accent)
        case .done: SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
        case .failed: SwiftUI.Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
      }
      .frame(width: 16)
      .animation(.spring(duration: 0.35, bounce: 0.5), value: step.status)
      // A long command goes under the words, so it can't squeeze them.
      VStack(alignment: .leading, spacing: 1) {
        SwiftUI.Text((step.status == .running ? step.words.now : step.words.past) ?? step.label).font(.subheadline)
        if let d = (step.status == .running ? nil : step.words.out) ?? step.words.small ?? (step.words == StepWords() ? step.detail : nil) {
          SwiftUI.Text(d).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.accent.opacity(0.85)).lineLimit(1)
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(step.status == .failed ? "Failed" : step.status == .done ? "Done" : "In progress")
  }
}

/// A live waveform while listening; `level` (0…1) rises as words come in.
struct Waveform: View {
  var level: Double = 0.4
  var tint: Color = Theme.accent
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(paused: reduceMotion)) { t in
      Canvas { ctx, size in
        let bars = 32
        let w = size.width / CGFloat(bars)
        let time = t.date.timeIntervalSinceReferenceDate
        for i in 0..<bars {
          let x = Double(i) / Double(bars - 1)
          let envelope = sin(x * .pi)                       // taller in the middle
          let wave = abs(sin(Double(i) * 0.55 + time * 6) * cos(Double(i) * 0.21 - time * 2.3))
          let h = max(0.08, (0.15 + 0.85 * wave) * envelope * level) * size.height
          let rect = CGRect(x: CGFloat(i) * w + w * 0.25, y: (size.height - h) / 2, width: w * 0.5, height: h)
          ctx.fill(Path(roundedRect: rect, cornerRadius: w * 0.25), with: .color(tint.opacity(0.5 + 0.5 * level)))
        }
      }
    }
  }
}
