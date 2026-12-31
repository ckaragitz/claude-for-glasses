import ClaudeKit
import PhotosUI
import QuickLook
import SwiftUI

struct HomeView: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""
  @State private var mode: Mode = .chat
  /// The Projects tab, which is no mode of its own on the glasses.
  @State private var onProjects = false
  /// They picked this tab while what they sent was being answered or starting.
  @State private var stays = false
  /// The glasses have gone on to another tab since, and the phone hasn't yet.
  @State private var behind = false
  @State private var showSettings = false
  @State private var showBell = false
  @State private var pickedPhoto: PhotosPickerItem?
  /// Waiting in the composer for a question about it.
  @State private var attached: UIImage?
  @State private var photoProblem = false
  @State private var keyboardUp = false
  @FocusState private var typing: Bool
  @State private var sent = 0
  @State private var nextUp: (item: CalendarItem, line: String)?
  @Environment(\.scenePhase) private var phase

  /// Things worth trying, going by what's set up. The clearer the habit, the sooner it's worth having.
  private var suggestions: [String] {
    var s = ["What's the weather this afternoon?", "Set a timer for ten minutes", "How do I say “where's the station” in Spanish?"]
    if model.settings.calendar { s.insert("Brief me on my day", at: 0) }
    if !model.library.memory.openTodos.isEmpty { s.insert("What's on my list?", at: 0) }
    return s + ["What can I say?"]
  }

  var body: some View {
    TabView(selection: tab) {
      ForEach([Mode.chat, .assistant, .agents], id: \.self) { tabPage($0) }
      ProjectsTab(status: status, inView: onProjects && !showSettings && !showBell, settings: $showSettings, bell: $showBell)
        .tabItem { Label("Projects", systemImage: "square.stack.3d.up.fill") }.tag(Page.projects).badge(model.boards.reduce(0) { $0 + $1.waiting.count })
      tabPage(.code)
    }
    .onChange(of: model.projectGo, openProjects)
    .sheet(isPresented: $showSettings) { SettingsView() }
    .sheet(isPresented: $showBell) { NotificationsView(go: openNotice) }
    .sheet(isPresented: Binding(get: { model.memoryOpen }, set: { model.memoryOpen = $0 })) {
      NavigationStack { MemoryView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.memoryOpen = false } } } }.tint(Theme.accent)
    }
    .sheet(isPresented: Binding(get: { model.feedbackOpen }, set: { model.feedbackOpen = $0 })) {
      NavigationStack { FeedbackView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.feedbackOpen = false } } } }.tint(Theme.accent)
    }
    .sheet(item: Binding(get: { model.pairing }, set: { model.pairing = $0 })) { PairingSheet(link: $0) }
    // The phone follows whatever the glasses are doing.
    .onChange(of: shown, follow)
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    // A scanned code matters more than the settings it was scanned from.
    .onChange(of: model.pairing, initial: true) { _, link in makeRoom(link != nil) }
    .onChange(of: model.memoryOpen) { _, open in makeRoom(open) }
    .onChange(of: model.feedbackOpen) { _, open in makeRoom(open) }
    .onChange(of: pickedPhoto) { _, item in
      guard let item else { return }
      photoProblem = false
      Task {
        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { attached = image; typing = true } else { photoProblem = true }
        pickedPhoto = nil
      }
    }
    .onChange(of: model.answerLanded) {
      // It was a question for Chat, so nothing is going to start.
      stays = false
      announce(plainInline(model.chat.text))
    }
    .onChange(of: model.chat.error) { _, e in if let e { announce(e) } }
    .onChange(of: typing || keyboardUp) { _, now in model.typing = now }
    .onChange(of: model.approvalsRaised) { sayRaised() }
    .onChange(of: model.alerts.map(\.id)) { old, _ in
      if let a = model.alerts.first(where: { !old.contains($0.id) }) { announce("\(a.attention.headline). \(a.attention.title)") }
    }
    .animation(.spring(duration: 0.4), value: model.runs.map(\.id))
    .animation(.spring(duration: 0.4), value: model.plans.map(\.id))
    .animation(.spring(duration: 0.4), value: model.turns.count)
    .animation(.spring(duration: 0.4), value: model.alerts)
    .animation(.spring(duration: 0.45), value: showsLens)
    .animation(.easeOut(duration: 0.3), value: model.screen == .listening)
    .onChange(of: phase, initial: true) { _, now in if now == .active { nextUp = model.nextUp() } }
    .onChange(of: model.screen) { _, now in if now == .home { nextUp = model.nextUp() } }
  }

  private enum Page: Hashable { case mode(Mode), projects }

  private func tabPage(_ m: Mode) -> some View { page(m).tabItem { Label(name(m), systemImage: symbol(m)) }.tag(Page.mode(m)).badge(waiting(m)) }

  /// What decides the tab.
  private struct Shown: Equatable {
    var screen: GlassesScreen
    var mode: Mode
    var projects = false
    /// It's a plan with a question for them, or ready for their yes.
    var asks = false
  }

  private var shown: Shown {
    let snap = model.snapshot
    guard case .plan(let id) = snap.screen else {
      let to = snap.screen.projectView != nil || [.listening, .check].contains(snap.screen) && (snap.draft?.intent ?? snap.listenIntent).project != nil
      return Shown(screen: snap.screen, mode: snap.mode, projects: to)
    }
    return Shown(screen: snap.screen, mode: snap.mode, asks: snap.run(id)?.feed.needsYou == true)
  }

  private var tab: Binding<Page> {
    Binding {
      onProjects ? .projects : .mode(mode)
    } set: { picked in
      onProjects = picked == .projects
      if case .mode(let m) = picked { mode = m }
      stays = model.screen == .starting || model.screen == .chat && model.chat.isBusy
      behind = false
    }
  }

  /// Two sheets can't be up at the same time, and this one wouldn't open.
  private func makeRoom(_ now: Bool) {
    guard now else { return }
    showSettings = false
    showBell = false
  }

  /// A notification leads to its thread. Written inside `body`, it takes Swift so long to check that GitHub's Mac has given up on it.
  private func openProjects(_ old: ProjectSpot?, _ to: ProjectSpot?) {
    guard to != nil else { return }
    onProjects = true
    makeRoom(true)
  }

  /// From the bell's list to where it's from. The glasses may be there already, and then nothing changes that would bring up its tab.
  private func openNotice(_ id: String) {
    showBell = false
    model.openOnPhone(id)
    guard model.projectGo == nil, !model.feedbackOpen else { return }
    mode = shown.mode
    onProjects = shown.projects
  }

  /// The one that came up just now, for VoiceOver. Others may have been waiting for longer.
  private func sayRaised() {
    guard let id = model.raised else { return }
    if let t = model.task(id), t.needsYou { return announce(t.question.map { "Claude has a question. \($0.asked.text)" } ?? "\(t.plan == nil || t.problem != nil ? "This needs a look" : "The plan is ready"). \(t.title)") }
    if let r = model.report(id), r.needsYou { return announce(r.stage == .asking ? "A question about your report. \(r.question?.text ?? "")" : "Your report is ready to read. \(r.title)") }
    guard let r = model.runs.first(where: { $0.id == id }) else { return }
    if let a = r.feed.approval { return announce("Needs your OK. \(a.action). \(r.title)") }
    if let q = r.feed.question { return announce("Claude has a question. \(q.text)") }
    if r.feed.done, GlassesScreens.failed(r.feed) { announce("It didn't finish. \(r.title)") }
  }

  private func follow(_ old: Shown, _ now: Shown) {
    let moved = old.mode != now.mode || old.projects != now.projects || behind
    // What they sent only begins, so it doesn't take them off the tab they've picked since. The change of tab waits for what's next.
    if stays, begins(old, now) {
      behind = moved
      return
    }
    stays = false
    behind = false
    // Not while they're typing: the field would go from under their fingers. The keyboard may still be on its way, or not be on the screen at all.
    if moved, now.screen != .home, !keyboardUp, !typing {
      mode = now.mode
      onProjects = now.projects
    }
  }

  private func begins(_ old: Shown, _ now: Shown) -> Bool {
    switch now.screen {
    // When it couldn't start, Chat says why, and that comes up.
    case .chat: return model.chat.isBusy
    case .starting: return true
    case .plan: return !now.asks
    case .run:
      if case .plan = old.screen { return true }
      return old.screen == .starting
    default: return false
    }
  }

  /// One tab: what the glasses show when it's about this, then what belongs here, and a field in thumb's reach.
  private func page(_ m: Mode) -> some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if m == .chat {
            if !model.isSetUp { setUpBanner }
            if !model.microphoneAllowed, model.glassesStatus == .connected { voiceBanner }
          }
          if model.screen == .listening, !showsLens, m == mode, !onProjects { listening }
          else if showsLens, !shown.projects, model.snapshot.mode == m {
            HudMirror(snap: model.snapshot, act: model.actions).transition(.opacity.combined(with: .scale(scale: 0.97)))
          } else if m == .chat { greeting }
          if m == .chat {
            if !model.memoryOffers.isEmpty { MemoryOffersCard() }
            if !model.library.memory.arrived.isEmpty { MemoryArrivedCard() }
            if model.screen == .home, let nextUp { upNext(nextUp.item, nextUp.line) }
            ForEach(model.library.reminders.sorted { $0.at < $1.at }) { ReminderRow(reminder: $0) }
          }
          // On every other tab, the bell has them.
          if m == .code { ForEach(model.alerts) { AlertCard(item: $0) } }
          switch m {
          case .chat: chatSection
          case .assistant: AssistantSection()
          case .agents: agentsSection
          case .code: codeSection
          }
          if m == .chat, !model.turns.isEmpty { earlier }
        }
        .padding(.horizontal, 20).padding(.bottom, 24)
      }
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom) { field(m) }
      .background(Theme.background)
      .navigationTitle(m == .chat ? "" : name(m))
      .navigationBarTitleDisplayMode(m == .chat ? .inline : .large)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { status }
        ToolbarItem(placement: .topBarTrailing) { BellButton(open: $showBell) }
        ToolbarItem(placement: .topBarTrailing) {
          Button { showSettings = true } label: { SwiftUI.Image(systemName: "gearshape") }.accessibilityLabel("Settings")
        }
      }
    }
  }

  private func name(_ m: Mode) -> String {
    switch m {
    case .chat: "Chat"
    case .assistant: "Assistant"
    case .agents: "Agents"
    case .code: "Code"
    }
  }

  private func symbol(_ m: Mode) -> String {
    switch m {
    case .chat: "bubble.left.fill"
    case .assistant: "note.text"
    case .agents: "person.2.fill"
    case .code: "chevron.left.forwardslash.chevron.right"
    }
  }

  /// Everything they handed over, the same list as on the glasses.
  private var jobs: [RunModel] { model.runs.filter { $0.mode != .code || $0.handed } }

  /// The ones they're still working out with Claude, or that wait for a computer.
  private func plans(_ m: Mode) -> [PlannedTask] { model.plans.filter { $0.stage != .starting && ($0.kind == .code ? m == .code || $0.handed : m == .agents) } }

  /// The ones that were only just sent.
  private var started: [Sending] { model.starting.filter { $0.mode != .code || $0.handed } }

  /// How many things on this tab need an answer, or are new.
  private func waiting(_ m: Mode) -> Int {
    model.runs.filter { $0.mode == m && $0.feed.needsYou }.count + (m == .code ? model.alerts.filter { $0.attention.kind != .finished }.count : 0)
      + (m == .agents || m == .code ? plans(m).filter(\.needsYou).count : 0) + (m == .agents ? jobs.filter { $0.fresh && !$0.feed.needsYou }.count : 0)
  }

  /// Says it to someone using VoiceOver.
  private func announce(_ s: String) {
    var a = AttributedString(s)
    a.accessibilitySpeechAnnouncementPriority = .high
    AccessibilityNotification.Announcement(a).post()
  }

  private var status: some View {
    Button { if model.glassesStatus == .needsRegistration { Task { await model.glasses.register() } } else { model.glasses.reopen() } } label: {
      HStack(spacing: 6) {
        PulsingDot(color: statusColor, pulsing: false)
        SwiftUI.Text(model.glassesStatus.short).font(.subheadline).foregroundStyle(Theme.secondary)
      }
      .fixedSize()
      // The bell and the gear always need their room.
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(model.glassesStatus.label).accessibilityInputLabels([model.glassesStatus.short, model.glassesStatus.label])
    .accessibilityHint(model.glassesStatus == .connected ? "" : model.glassesStatus == .closed ? "Opens Claude on your glasses" : "Tries to connect again")
  }

  // MARK: Hero

  /// What the glasses show takes the orb's place once there's something to see.
  private var showsLens: Bool {
    switch model.screen {
    case .home: false
    case .listening:
      switch model.snapshot.listenIntent {
      case .command, .ask, .agentTask, .codeTask: false
      default: true
      }
    default: true
    }
  }

  private var greeting: some View {
    let snap = model.snapshot, small = !model.turns.isEmpty || !model.chat.text.isEmpty
    return VStack(spacing: 8) {
      StarburstView(active: model.chat.isBusy, size: small ? 36 : 52).padding(.bottom, 8)
      SwiftUI.Text(snap.greeting ?? hello).font(small ? .title2.bold() : .largeTitle.bold())
      SwiftUI.Text(snap.hint ?? snap.greetingLine ?? (snap.handsFree ? "Just say “Claude,” and ask." : "Press the action button, or type below."))
        .font(.body).foregroundStyle(Theme.secondary)
    }
    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    .padding(.top, small ? 8 : 90).padding(.bottom, small ? 4 : 70)
  }

  private var listening: some View {
    let now = model.snapshot, heard = now.partialTranscript
    return VStack(spacing: 20) {
      Waveform(level: heard.isEmpty || now.goesOut ? 0.35 : 0.8).frame(width: 200, height: 48)
      SwiftUI.Text(heard.isEmpty ? "Listening…" : GlassesScreens.tail(heard, 140))
        .font(.title2.bold()).foregroundStyle(heard.isEmpty ? Theme.secondary : .primary).multilineTextAlignment(.center)
        .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: heard)
      // Always there, so the words don't move when it comes up.
      SwiftUI.Text("Sending…").font(.subheadline).foregroundStyle(Theme.secondary).opacity(now.goesOut ? 1 : 0).accessibilityHidden(!now.goesOut)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 110)
    .transition(.opacity)
  }

  private var hello: String {
    let name = model.settings.situation.name.split(separator: " ").first.map { ", \($0)" } ?? ""
    switch Calendar.current.component(.hour, from: Date()) {
    case 5..<12: return "Good morning\(name)"
    case 12..<18: return "Good afternoon\(name)"
    default: return "Good evening\(name)"
    }
  }

  private func upNext(_ item: CalendarItem, _ line: String) -> some View {
    Button { model.submit("Brief me on \(item.title)", intent: .command) } label: {
      HStack(spacing: 14) {
        SwiftUI.Text(item.start.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          if !line.isEmpty { SwiftUI.Text(line).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2) }
        }
        Spacer(minLength: 0)
      }
      .padding(16).card()
    }
    .buttonStyle(.plain).accessibilityHint("Briefs you on it")
  }

  /// What to say here.
  private func field(_ m: Mode) -> some View {
    Group {
      switch m {
      case .agents where model.agentsOff: EmptyView()
      case .agents:
        TaskField(placeholder: chosen.map { "Hand \($0.name) a job" } ?? "Hand off a job", icon: "arrow.up", tint: Theme.accent, text: draft("agents")) {
          model.startAgent($0, with: chosen)
        }
      case .code where model.codeReady:
        TaskField(placeholder: "Build or fix something", icon: "arrow.up", tint: Theme.accent, text: draft("code")) { model.sendTask($0) }
      default: composer
      }
    }
    .floating().padding(.horizontal, 16).padding(.bottom, 8)
  }

  private var statusColor: Color {
    switch model.glassesStatus {
    case .connected: .green
    case .failed: .red
    case .needsRegistration, .closed: Theme.secondary
    default: .yellow
    }
  }

  private var setUpBanner: some View {
    Button { showSettings = true } label: {
      HStack(spacing: 12) {
        ClawdView(mood: .idle, size: 34)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(model.isDemo ? "You're in demo mode" : "Not set up yet").font(.subheadline.weight(.semibold))
          SwiftUI.Text("\(model.isDemo ? "These answers are samples. " : "")Connect your Mac to use your Claude plan, or add an API key.").font(.caption).foregroundStyle(Theme.secondary)
        }
        Spacer()
        SwiftUI.Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
      }
      .padding(14)
      .card()
    }
    .buttonStyle(.plain)
  }

  private var voiceBanner: some View {
    Button { Task { await model.allowMicrophone() } } label: {
      HStack(spacing: 12) {
        SwiftUI.Image(systemName: "waveform").font(.title2).foregroundStyle(Theme.accent)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text("Turn on voice").font(.subheadline.weight(.semibold))
          SwiftUI.Text("Then just say “Claude, …”. The Meta AI app will ask you to allow it.").font(.caption).foregroundStyle(Theme.secondary)
        }
        Spacer()
        SwiftUI.Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
      }
      .padding(14)
      .card()
    }
    .buttonStyle(.plain)
  }

  private var chatSection: some View {
    VStack(alignment: .leading, spacing: 22) {
      if photoProblem { SwiftUI.Text("Couldn't open that photo. Try another one.").font(.footnote).foregroundStyle(.orange) }
      if model.prompt == nil { ideas }
      if !model.chat.text.isEmpty { answer }
      if model.chat.error != nil, model.snapshot.canRetry {
        Button { model.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }.buttonStyle(.bordered).tint(Theme.accent)
      }
    }
  }

  private var composer: some View {
    HStack(spacing: 6) {
      if let attached {
        Button { self.attached = nil } label: {
          SwiftUI.Image(uiImage: attached).resizable().scaledToFill().frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) { SwiftUI.Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.white, .black).offset(x: 5, y: -5) }
        }
        .buttonStyle(.plain).accessibilityLabel("Remove the photo")
      }
      TextField("Ask Claude anything", text: $draft, prompt: SwiftUI.Text(attached == nil ? model.reportAsks ?? "Ask Claude anything" : "Ask about this photo").foregroundStyle(Theme.secondary), axis: .vertical)
        .lineLimit(1...4)
        .focused($typing)
        .submitLabel(.send)
        .onSubmit(send)
        .sends($draft, send)
      PhotosPicker(selection: $pickedPhoto, matching: .images) {
        SwiftUI.Image(systemName: "photo").font(.title3).foregroundStyle(Theme.secondary).hitTarget()
      }
      .accessibilityLabel("Ask about a photo")
      if model.snapshot.visionEnabled, !model.deaf {
        Button { model.actions.look() } label: { SwiftUI.Image(systemName: "eye").font(.title3).foregroundStyle(Theme.secondary).hitTarget() }
          .accessibilityLabel("Look through the glasses")
      }
      if model.chat.isBusy, draft.isEmpty, attached == nil {
        Button { model.stopChat() } label: {
          SwiftUI.Image(systemName: "stop.fill").font(.title3.weight(.semibold)).foregroundStyle(.black).frame(width: 40, height: 40).background(Theme.accent, in: Circle())
        }
        .accessibilityLabel("Stop")
      } else if model.screen == .listening {
        Button { model.actions.back() } label: {
          SwiftUI.Image(systemName: "xmark").font(.title3.weight(.semibold)).foregroundStyle(.black).frame(width: 40, height: 40).background(Theme.accent, in: Circle())
        }
        .accessibilityLabel("Cancel")
      } else if draft.isEmpty, attached == nil, !model.deaf {
        Button { model.listen(.command) } label: {
          SwiftUI.Image(systemName: "waveform").font(.title3.weight(.semibold))
            .foregroundStyle(.black).frame(width: 44, height: 44)
            .background(Theme.accent, in: Circle())
        }
        .accessibilityLabel("Talk on the glasses")
      } else {
        Button(action: send) {
          SwiftUI.Image(systemName: "arrow.up").font(.title3.weight(.bold))
            .symbolEffect(.bounce, value: sent)
            .foregroundStyle(.black).frame(width: 40, height: 40).background(canSend ? Theme.accent : Theme.raised, in: Circle())
        }
        .disabled(!canSend)
        .accessibilityLabel("Send")
      }
    }
    .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 2)
  }

  private var ideas: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(suggestions, id: \.self) { s in
          Button { model.submit(s, intent: .command) } label: {
            SwiftUI.Text(s).font(.footnote.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 10).background(Theme.surface, in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
    }
    .scrollClipDisabled()
  }

  private var canSend: Bool { attached != nil || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// The current answer stays here, whatever the glasses have moved on to.
  private var answer: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let p = model.prompt { SwiftUI.Text(p).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary) }
      StreamingText(text: model.chat.text, writing: model.chat.phase == .writing && !model.chat.done, size: 16).textSelection(.enabled)
      if model.chat.done {
        if model.chat.done, let note = model.chat.note { SwiftUI.Text(note).font(.caption).foregroundStyle(Theme.secondary) }
        if !model.chat.sources.isEmpty {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
              ForEach(model.chat.sources.prefix(5), id: \.url) { s in if let u = URL(string: s.url) { Link(s.domain, destination: u).font(.footnote) } }
            }
          }
        }
        answerActions
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private var answerActions: some View {
    HStack(spacing: 10) {
      Button { UIPasteboard.general.string = model.chat.text } label: {
        Label("Copy", systemImage: "doc.on.doc").hitTarget()
      }
      Button { model.saveAnswer("Save that") } label: { Label("Save", systemImage: "note.text.badge.plus").hitTarget() }
      Button { model.newConversation() } label: {
        Label("New chat", systemImage: "plus.bubble").hitTarget()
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
    guard canSend else { return }
    sent += 1
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines), photo = attached
    draft = ""
    attached = nil
    typing = false
    keyboardUp = false
    if let photo { model.submit(text.isEmpty ? "What's in this photo?" : text, intent: .ask, photo: photo) } else { model.submit(text, intent: .command) }
    // The answer may be on another tab.
    stays = false
    behind = false
    if model.screen != .home {
      mode = model.snapshot.mode
      onProjects = shown.projects
    }
  }

  // MARK: Agents

  private var agentsSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Spacer()
        if model.settings.autoApprove { Pill(text: "Auto mode", color: Theme.accent) }
        NavigationLink { AgentsSetupView() } label: { Label("Connect", systemImage: "plus") }
          .font(.footnote.weight(.semibold)).tint(Theme.accent)
      }
      if !model.settings.agents.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            agentChip(nil, "Claude")
            ForEach(model.settings.agents) { agentChip($0, $0.name) }
          }
        }
      }
      if model.agentsOff {
        VStack(alignment: .leading, spacing: 8) {
          SwiftUI.Text("Agents need Remote").font(.subheadline.weight(.semibold))
          SwiftUI.Text("They run in the cloud, in your Anthropic account, so they need an API key. Until then, ask for slides, a document or research, and your Mac does it on your Claude plan.")
            .font(.footnote).foregroundStyle(Theme.secondary)
          NavigationLink("Add an API key") { KeySetupView() }.font(.footnote.weight(.semibold)).tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14).card()
      } else if jobs.isEmpty, started.isEmpty, plans(.agents).isEmpty {
        SwiftUI.Text("Agents work in the cloud on your Anthropic account and keep going while you do other things. Connect the ones you've built and call them by name.")
          .font(.footnote).foregroundStyle(Theme.secondary)
      }
      if !plans(.agents).isEmpty {
        group("PLANNING")
        ForEach(plans(.agents)) { PlanCard(task: $0).transition(.opacity) }
      }
      let going = jobs.filter { $0.feed.needsYou || $0.feed.isBusy }
      let over = jobs.filter { !$0.feed.needsYou && !$0.feed.isBusy }
      if !going.isEmpty || !started.isEmpty {
        group("RUNNING")
        ForEach(started) { StartingRow(job: $0).transition(.opacity) }
        ForEach(going) { RunCard(run: $0).transition(.opacity) }
      }
      if !over.isEmpty {
        group("DONE")
        ForEach(over) { FinishedJob(run: $0, inView: mode == .agents && !onProjects && !showSettings).transition(.opacity) }
      }
    }
  }

  private func group(_ title: String) -> some View {
    SwiftUI.Text(title).font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
  }

  private func draft(_ place: String) -> Binding<String> {
    Binding(get: { model.drafts[place] ?? "" }, set: { model.drafts[place] = $0 })
  }

  @State private var chosenId: String?
  private var chosen: ConnectedAgent? { model.settings.agents.first { $0.id == chosenId } }

  private func agentChip(_ a: ConnectedAgent?, _ name: String) -> some View {
    let on = a?.id == chosen?.id
    return Button { chosenId = a?.id } label: {
      HStack(spacing: 6) {
        ClawdView(mood: on ? .happy : .idle, size: 18)
        SwiftUI.Text(name).font(.footnote.weight(.semibold))
      }
      .padding(.horizontal, 12).padding(.vertical, 8)
      .background(on ? Theme.accent.opacity(0.25) : Theme.surface, in: Capsule())
      .overlay(Capsule().strokeBorder(on ? Theme.accent : Theme.hairline))
    }
    .buttonStyle(.plain)
  }

  private func runs(_ mode: Mode) -> some View {
    ForEach(model.runs.filter { $0.mode == mode }) { run in
      RunCard(run: run)
        .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity).combined(with: .offset(y: 20)),
                                removal: .opacity.combined(with: .scale(scale: 0.95))))
    }
  }

  // MARK: Code (optional)

  @ViewBuilder private var codeSection: some View {
    if !model.codeReady {
      VStack(alignment: .leading, spacing: 14) {
        PromptLine(text: "claude", cursor: true)
        SwiftUI.Text("Ship code by talking").font(Theme.title(22))
        SwiftUI.Text("Connect your Mac to talk to the Claude Code session you left open, or use a coding agent that works in your GitHub repos. Set up as many as you like and switch any time.")
          .font(.footnote).foregroundStyle(Theme.secondary)
        NavigationLink { CodeSetupView() } label: {
          SwiftUI.Text("Set up Code mode").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
      }
      .padding(16)
      .card()
    } else {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Spacer()
          destinationMenu
        }
        let rows = model.codeSessions.filter { s in !model.runs.contains { $0.id == s.id } }
        if let tally = GlassesScreens.tally(GlassesScreens.board(model.snapshot)) {
          SwiftUI.Text(tally).font(Theme.title(20)).contentTransition(.numericText())
        }
        ForEach(plans(.code)) { PlanCard(task: $0).transition(.opacity) }
        sessions("NEEDS YOU", rows, .needs)
        ForEach(model.starting.filter { $0.mode == .code }) { StartingRow(job: $0).transition(.opacity) }
        runs(.code)
        sessions("WORKING", rows, .working)
        sessions("DONE", rows, .done)
        sessions("EARLIER", rows, .earlier, most: 5)
      }
      .animation(.snappy, value: model.codeSessions)
      // True for as long as they're looking at it. In a pocket the app goes on running, and asking all the time would cost battery.
      .task(id: phase) {
        while phase == .active, !Task.isCancelled {
          model.refreshCodeSessions()
          try? await Task.sleep(for: .seconds(5))
        }
      }
    }
  }

  /// One group of the board. Tap a session to open it, or the waveform to talk to it.
  @ViewBuilder private func sessions(_ title: String, _ all: [CodeSession], _ state: CodeSession.State, most: Int = 40) -> some View {
    let rows = all.filter { $0.state == state }.prefix(most)
    if !rows.isEmpty {
      SwiftUI.Text(title).font(.caption2.weight(.bold)).tracking(1).foregroundStyle(state == .needs ? Theme.accent : Theme.secondary)
      ForEach(Array(rows)) { s in
        HStack(spacing: 12) {
          Button { model.openSession(s.id) } label: {
            HStack(spacing: 12) {
              SwiftUI.Image(systemName: state == .needs ? "exclamationmark.triangle.fill" : icon(s.origin))
                .foregroundStyle(state == .needs || state == .working ? Theme.accent : Theme.secondary).frame(width: 26)
              VStack(alignment: .leading, spacing: 2) {
                SwiftUI.Text(s.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                SwiftUI.Text(AppModel.detail(of: s)).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.leading)
              }
              Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          // One in a terminal that isn't linked can only be watched.
          if s.origin != .open, state != .needs, s.origin != .project || s.inPlay {
            Button { model.listen(.codePickup(sessionId: s.id)) } label: { SwiftUI.Image(systemName: "waveform").foregroundStyle(Theme.secondary).hitTarget() }
              .accessibilityLabel("Talk to \(s.title)")
          }
        }
        .padding(12)
        .card(16)
      }
    }
  }

  private func icon(_ o: CodeSession.Origin) -> String {
    switch o {
    case .open: "terminal"
    case .background: "moon.stars"
    case .terminal: "terminal.fill"
    case .keyboard: "laptopcomputer"
    case .glasses: "eyeglasses"
    case .cloud: "cloud"
    case .cowork: "macwindow"
    case .project: "square.stack.3d.up"
    }
  }

  /// Where code runs, one tap to change.
  private var destinationMenu: some View {
    Menu {
      ForEach(model.settings.code.targets) { t in
        Button { model.useTarget(t.id) } label: {
          Label("\(t.name): \(model.detail(of: t))", systemImage: t.id == model.settings.code.active?.id ? "checkmark" : t.backend == .agent ? "sparkles" : "laptopcomputer")
        }
      }
    } label: {
      HStack(spacing: 6) {
        Circle().fill(model.codePanel?.offline == true ? Color.orange : Theme.green).frame(width: 7, height: 7)
        SwiftUI.Text(model.codeLabel).font(.system(.caption, design: .monospaced).weight(.semibold))
        SwiftUI.Image(systemName: "chevron.up.chevron.down").font(.caption2)
      }
      .foregroundStyle(Theme.accent)
      .padding(.horizontal, 10).padding(.vertical, 6)
      .background(Theme.accent.opacity(0.12), in: Capsule())
    }
    .accessibilityLabel("Send code to")
    .accessibilityValue(model.codeLabel + (model.codePanel?.offline == true ? ", not answering" : ""))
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
        .card()
      }
    }
  }
}

/// A job that was just sent, before anyone has answered. It turns into its card as soon as they do.
struct StartingRow: View {
  @Environment(AppModel.self) private var model
  var job: Sending

  var body: some View {
    let row = RunSummary.starting(job)
    HStack(spacing: 10) {
      ModeMark(mode: job.mode, active: true, size: 26)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(row.title).font(.subheadline.weight(.semibold)).lineLimit(2)
        SwiftUI.Text(GlassesScreens.inShort(row, model.snapshot)).font(.caption).foregroundStyle(Theme.secondary)
      }
      Spacer()
      Button("Stop") { model.stopStarting(job) }.font(.footnote.weight(.semibold)).tint(Theme.accent).disabled(job.stop)
    }
    .padding(14)
    .card()
  }
}

/// A job that's over: one line with how it came out, and the whole card behind it. A new one is open already.
struct FinishedJob: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
  var run: RunModel
  /// Its tab is the one on screen.
  var inView: Bool
  @State private var open = false

  var body: some View {
    Group {
      if open {
        RunCard(run: run) { open = false }
      } else {
        let job = model.summary(of: run)
        Button { open = true } label: {
          HStack(spacing: 10) {
            ModeMark(mode: run.mode, active: false, size: 26, mood: run.feed.mood)
            VStack(alignment: .leading, spacing: 2) {
              SwiftUI.Text(run.title).font(.subheadline.weight(.semibold)).lineLimit(1)
              SwiftUI.Text(GlassesScreens.inShort(job, model.snapshot)).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if run.fresh { Pill(text: "New", color: Theme.accent) }
            SwiftUI.Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
          }
          .padding(14).contentShape(Rectangle()).card()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows what came out")
      }
    }
    .animation(.snappy, value: open)
    .onChange(of: open) { _, now in if now { model.saw(run.id) } }
    // Only while they're looking: a job can finish with the iPhone in a pocket.
    .onChange(of: run.fresh && inView && phase == .active, initial: true) { _, now in if now { open = true } }
  }
}

struct RunCard: View {
  @Environment(AppModel.self) private var model
  var run: RunModel
  /// Folds it up again, on a list of finished ones.
  var close: (() -> Void)?
  /// Kept in the model, so it survives a change of mode.
  private var reply: String { get { model.drafts[run.id] ?? "" } nonmutating set { model.drafts[run.id] = newValue } }
  private var replying: Binding<String> { Binding(get: { reply }, set: { reply = $0 }) }
  @State private var preview: URL?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ModeMark(mode: run.mode, active: run.feed.isBusy, size: 30, mood: run.feed.mood)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(run.title).font(.headline)
          SwiftUI.Text(GlassesScreens.label(run.feed)).font(.caption).foregroundStyle(Theme.accent)
        }
        Spacer()
        Menu {
          Button("Show on glasses") { model.show(.run(run.id)) }
          if run.feed.isBusy, !model.codeSessions.contains(where: { $0.id == run.id && $0.origin == .open }) { Button("Stop", role: .destructive) { model.stop(runId: run.id) } }
          Button(model.settings.deleteAgentSessions ? "Dismiss and delete" : "Dismiss", role: .destructive) {
            model.dismiss(runId: run.id)
          }
        } label: {
          SwiftUI.Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Theme.secondary).hitTarget()
        }
        .accessibilityLabel("Options for \(run.title)")
        if let close {
          Button(action: close) { SwiftUI.Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).hitTarget() }
            .accessibilityLabel("Close \(run.title)")
        }
      }
      ForEach(run.feed.steps.suffix(4)) {
        StepRow(step: $0).transition(.move(edge: .bottom).combined(with: .opacity))
      }
      if !run.feed.text.isEmpty {
        // What Claude Code said between two steps isn't the answer.
        StreamingText(text: run.detailed ? run.feed.answer : run.feed.text, writing: run.feed.phase == .writing && !run.feed.done, size: 15)
      }
      if let note = run.feed.note { SwiftUI.Text(note).font(.caption).foregroundStyle(Theme.secondary) }
      ForEach(run.files) { f in
        HStack(spacing: 12) {
          Button { preview = f.url } label: { Label(f.name, systemImage: "doc.richtext").font(.subheadline.weight(.semibold)).lineLimit(1) }
          Spacer()
          if let link = f.driveLink { Link("Drive", destination: link).font(.footnote) }
          else if model.driveConnected { Button("Save to Drive") { model.saveToDrive(f, from: run) }.font(.footnote) }
          ShareLink(item: f.url) { SwiftUI.Image(systemName: "square.and.arrow.up") }
        }
        .tint(Theme.accent).padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
      }
      if !run.missing.isEmpty {
        Button { model.save(run.missing, from: run) } label: {
          Label(run.missing.count == 1 ? "Get \(run.missing[0].name)" : "Get \(run.missing.count) files", systemImage: "arrow.down.circle")
        }
        .buttonStyle(.bordered).tint(Theme.accent)
      }
      if let error = run.feed.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
      if let a = run.feed.approval {
        VStack(alignment: .leading, spacing: 8) {
          SwiftUI.Text("Wants to: \(fullAction(a.action, tool: a.tool))").font(.subheadline.weight(.semibold))
          ExactApproval(text: a.code ?? "", tool: a.tool, box: Theme.surface) { model.decide(runId: run.id, approvalId: a.id, allow: $0) }.id(a.id)
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
        .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.9).combined(with: .opacity)))
      }
      if let q = run.feed.question {
        VStack(alignment: .leading, spacing: 8) {
          SwiftUI.Text(q.text).font(.subheadline.weight(.semibold))
          ForEach(q.options, id: \.self) { o in
            Button(o) { model.answer(runId: run.id, questionId: q.id, with: o) }.buttonStyle(.bordered).tint(Theme.accent)
          }
          TextField("Or type an answer…", text: replying).submitLabel(.send).onSubmit {
            let t = reply
            reply = ""
            if !t.isEmpty { model.answer(runId: run.id, questionId: q.id, with: t) }
          }
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
      }
      if run.feed.done {
        ForEach(run.feed.ideas.prefix(3), id: \.self) { idea in
          Button(idea) { model.doIdea(run.id, idea, spoken: true) }.buttonStyle(.bordered).tint(Theme.accent)
        }
        HStack {
          TextField("Follow up…", text: replying).submitLabel(.send).onSubmit(followUp)
          Button(action: followUp) { SwiftUI.Image(systemName: "arrow.up.circle.fill").font(.title2).hitTarget() }
            .accessibilityLabel("Send follow-up")
            .tint(Theme.accent).disabled(reply.isEmpty)
        }
      }
    }
    .padding(14)
    .card()
    .attentionPulse(run.feed.needsYou, cornerRadius: 22)
    .quickLookPreview($preview)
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

struct TaskField: View {
  var placeholder: String
  var icon: String
  var tint: Color
  @Binding var text: String
  var send: (String) -> Void

  var body: some View {
    HStack(spacing: 10) {
      TextField(placeholder, text: $text, prompt: SwiftUI.Text(placeholder).foregroundStyle(Theme.secondary), axis: .vertical)
        .lineLimit(1...4).submitLabel(.go).onSubmit(go).sends($text, go)
      Button(action: go) { SwiftUI.Image(systemName: icon).font(.title3.weight(.bold)).foregroundStyle(text.isEmpty ? Theme.secondary : .black)
          .frame(width: 44, height: 44).background(text.isEmpty ? Theme.raised : tint, in: Circle()) }
        .disabled(text.isEmpty).accessibilityLabel("Send")
    }
    .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 6)
  }

  private func go() {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    text = ""
    send(t)
  }
}

/// A terminal or background session that wants an answer.
struct AlertCard: View {
  @Environment(AppModel.self) private var model
  var item: AlertItem

  var body: some View {
    let a = item.attention
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ModeMark(mode: .code, active: true, size: 30)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(a.headline).font(.headline)
          SwiftUI.Text([a.project, a.title].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.accent).lineLimit(1)
        }
        Spacer()
      }
      if a.kind == .approval {
        SwiftUI.Text("Wants to: \(fullAction(approvalAction((a.tool ?? "bash").lowercased()), tool: a.tool))").font(.subheadline.weight(.semibold))
        ExactApproval(text: a.text, tool: a.tool) { model.settle(item, allow: $0) }.id(item.id)
      } else if !a.text.isEmpty { PromptLine(text: a.text) }
      if a.kind != .approval {
        HStack {
          Button("Open") { model.settle(item, allow: nil) }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
          Button("Dismiss") { model.dismiss(alert: item) }.buttonStyle(.bordered)
        }
      }
    }
    .padding(14)
    .card()
    .attentionPulse(a.kind != .finished, cornerRadius: 22)
    .transition(.move(edge: .top).combined(with: .opacity))
  }
}

/// What's being approved, word for word, and what to press. As long as a part of it isn't on the card, there's no Allow.
struct ExactApproval: View {
  var text: String
  var tool: String?
  /// All of it from the start, where there's room.
  var whole = false
  var box = Theme.raised
  var waits = false
  /// Nil when it can only be answered in the Claude app.
  var decide: ((Bool) -> Void)?
  @State private var opened = false

  var body: some View {
    let start = whole || opened ? nil : opening(of: text), lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
    VStack(alignment: .leading, spacing: 12) {
      if !text.isEmpty {
        CodeText(code: start ?? text, lang: codeLang(tool: tool), size: 13)
          .mask { if start == nil { Rectangle() } else { LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .black.opacity(0.15), location: 1)], startPoint: .top, endPoint: .bottom) } }
          .padding(12).background(box, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      if let gap = missing(text) { SwiftUI.Text(gap).font(.footnote).foregroundStyle(.orange) }
      HStack(spacing: 10) {
        if start == nil {
          if let decide { Button { decide(true) } label: { wide("Allow") }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black) }
        } else {
          Button { withAnimation(.snappy) { opened = true } } label: { wide(lines > 1 ? "Show all \(lines) lines" : "Show all of it") }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
        }
        if let decide { Button { decide(false) } label: { wide("Deny") }.buttonStyle(.bordered) }
      }
      .disabled(waits)
    }
  }

  private func wide(_ s: String) -> some View { SwiftUI.Text(s).font(.headline).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity).padding(.vertical, 5) }
}

struct ReminderRow: View {
  @Environment(AppModel.self) private var model
  var reminder: Reminder
  var body: some View {
    HStack(spacing: 12) {
      SwiftUI.Image(systemName: reminder.isTimer ? "timer" : reminder.every == nil ? "bell.fill" : "repeat").foregroundStyle(Theme.accent).frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(reminder.text.isEmpty ? "Timer" : reminder.text).font(.subheadline.weight(.semibold))
        if reminder.isTimer, reminder.at.timeIntervalSinceNow < 3600 {
          SwiftUI.Text(reminder.at, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
        } else { SwiftUI.Text(reminder.when().prefix(1).uppercased() + reminder.when().dropFirst()).font(.caption).foregroundStyle(Theme.secondary) }
      }
      Spacer()
      Button { model.dropReminder(reminder.id) } label: { SwiftUI.Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary).hitTarget() }
        .buttonStyle(.plain).accessibilityLabel("Cancel \(reminder.title)")
    }
    .padding(12)
    .card(16)
  }
}

/// Asks before connecting to the computer whose QR code was scanned.
struct PairingSheet: View {
  @Environment(AppModel.self) private var model
  var link: PairingLink
  @State private var working = false
  @State private var problem: String?

  var body: some View {
    ScrollView { VStack(spacing: 18) {
      ModeMark(mode: .code, active: true, size: 84).padding(.top, 30)
      SwiftUI.Text("Connect \(link.name)?").font(Theme.title(28))
      SwiftUI.Text(link.host).font(.system(.footnote, design: .monospaced)).foregroundStyle(Theme.accent)
      SwiftUI.Text("What you ask Code mode to do will run on this computer, and it can answer your questions on your Claude plan while it's awake. Only continue if you just scanned the code on its screen.")
        .font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
      if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }
    }.padding(24) }
    .scrollBounceBehavior(.basedOnSize)
    .safeAreaInset(edge: .bottom) { VStack(spacing: 14) {
      Button {
        working = true
        Task {
          problem = await model.acceptPairing(link)
          working = false
        }
      } label: {
        Group { if working { ProgressView() } else { SwiftUI.Text("Connect").font(.headline) } }
          .foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 16)
          .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
      .disabled(working)
      Button("Not now") { model.pairing = nil }.tint(Theme.secondary)
    }.padding(24) }
    .presentationDetents([.large])
  }
}
