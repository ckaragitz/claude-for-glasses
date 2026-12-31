import ClaudeKit
import SwiftUI

// Claude Projects on the iPhone, the way the Claude app has them: the project you talk to, and its threads around it.

/// Where they are on the Projects tab.
enum ProjectPlace: Hashable {
  case project(String), thread(ProjectSpot)
  /// What a project and its threads tell each other.
  case told(String)
  case settings, setup

  var project: String? {
    switch self { case .project(let id), .told(let id): id; case .thread(let s): s.project; case .settings, .setup: nil }
  }
}

struct ProjectsTab<Status: View>: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
  var status: Status
  /// The tab is the one they're on.
  var inView: Bool
  @Binding var settings: Bool
  @Binding var bell: Bool
  @State private var path: [ProjectPlace] = []

  var body: some View {
    NavigationStack(path: $path) {
      ProjectList()
        .background(Theme.background)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) { status }
          ToolbarItem(placement: .topBarTrailing) { BellButton(open: $bell) }
          ToolbarItem(placement: .topBarTrailing) {
            Button { settings = true } label: { SwiftUI.Image(systemName: "gearshape") }.accessibilityLabel("Settings")
          }
        }
        .navigationDestination(for: ProjectPlace.self) { place in
          switch place {
          case .project(let id): ProjectPage(id: id)
          case .thread(let spot): ThreadPage(spot: spot)
          case .told(let id): ToldPage(id: id)
          case .settings: ProjectSettingsView()
          case .setup: CloudThreadsView()
          }
        }
    }
    // A notification leads right to its thread.
    .onChange(of: model.projectGo, initial: true) { _, to in
      guard let to else { return }
      path = to.isLead ? [.project(to.project)] : [.project(to.project), .thread(to)]
      model.projectGo = nil
    }
    .onChange(of: inView ? path.last?.project : nil, initial: true) { _, open in model.projectOpen = open }
    // What they look at is as new as it gets.
    .onChange(of: inView && phase == .active, initial: true) { _, on in if on { model.loadProjects() } }
  }
}

// MARK: Pieces

/// A picture from ClaudeKit, at the iPhone's own sharpness.
struct ArtView: View {
  var art: Art
  /// How wide it should be. Nil is its own size.
  var width: CGFloat?
  @Environment(\.displayScale) private var scale

  var body: some View {
    let w = width ?? art.width
    SwiftUI.Image(uiImage: ArtPicture.image(art, scale: scale * w / art.width) ?? UIImage()).resizable().frame(width: w, height: art.height * w / art.width)
      .accessibilityHidden(true)
  }
}

/// A thread's circle, or the star for the orchestrator. Its light doesn't take up any room.
struct ThreadCircle: View {
  var look: ThreadLook
  var size: CGFloat = 40
  init(_ t: ProjectThread, size: CGFloat = 40) { look = ThreadLook(t); self.size = size }
  init(look: ThreadLook, size: CGFloat = 40) { self.look = look; self.size = size }

  var body: some View {
    ArtView(art: Art.alone(look, size: size)).padding(size * (1 - Art.room) / 2)
  }
}

/// How long ago, and it stays true.
struct Ago: View {
  var date: Date
  var body: some View {
    TimelineView(.everyMinute) { c in SwiftUI.Text(ago(date, now: max(c.date, .now))).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1).fixedSize() }
  }
}

/// Opens a page in the Claude app, or on the web. Only real web addresses.
struct OpenInClaude: View {
  var url: URL?
  var label = "Claude"
  var body: some View {
    if let url, url.scheme == "https" {
      Link(destination: url) { Label(label, systemImage: "arrow.up.forward.square").labelStyle(.titleAndIcon) }.accessibilityHint("Opens it in the Claude app")
    }
  }
}

/// Puts it on the glasses, and shows that it did.
struct ShowOnGlasses: View {
  @Environment(AppModel.self) private var model
  var action: () -> Void
  @State private var done = false

  var body: some View {
    Button { action(); done = true } label: { SwiftUI.Image(systemName: done ? "checkmark" : "eyeglasses").contentTransition(.symbolEffect(.replace)) }
      .disabled(model.deaf).accessibilityLabel(done ? "It's on your glasses" : "Show on glasses").accessibilityHint(model.deaf ? "Your glasses aren't connected" : "")
      .sensoryFeedback(.success, trigger: done) { $1 }
      .task(id: done) {
        guard done else { return }
        try? await Task.sleep(for: .seconds(2))
        done = false
      }
  }
}

extension ProjectBoard {
  /// It works on nothing that has a name, so they have to give it one.
  var nameless: Bool { name == "Project" }
}

extension ProjectThread {
  /// Orange is for what waits for them.
  var tint: Color { state == .needs ? Color(red: 0xEE / 255, green: 0x9A / 255, blue: 0x7E / 255) : Theme.secondary }
}

extension View {
  func groupTitle() -> some View { font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary).padding(.horizontal, 4) }
}

// MARK: Every project

struct ProjectList: View {
  @Environment(AppModel.self) private var model
  /// Who the words in the field are for.
  @State private var chosen: String?
  /// They want to see what's on the glasses.
  @State private var lens = false

  static let newProject = URL(string: "https://claude.ai/code/projects/browse")!

  var body: some View {
    let all = model.everyBoard, pinned = all.filter { model.settings.pinnedProjects.contains($0.id) }, rest = all.filter { !model.settings.pinnedProjects.contains($0.id) }
    let to = all.first { $0.id == chosen } ?? all.first
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if onGlasses { mirror }
        HStack {
          SwiftUI.Text("Projects").font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.5)
          Spacer()
          Link(destination: Self.newProject) {
            Label("New project", systemImage: "arrow.up.forward.square").labelStyle(.titleAndIcon).font(.subheadline.weight(.semibold))
              .foregroundStyle(.black).padding(.horizontal, 16).padding(.vertical, 10).background(.white, in: Capsule())
          }
          .accessibilityHint("Opens the Claude app")
        }
        if all.isEmpty { empty } else {
          if let mac = asleep { Label("\(mac) isn't answering. This is how it was.", systemImage: "moon.zzz").font(.footnote).foregroundStyle(Theme.secondary) }
          if !pinned.isEmpty {
            SwiftUI.Text("PINNED").groupTitle().padding(.top, 6)
            ForEach(pinned) { card($0) }
            if !rest.isEmpty { SwiftUI.Text("ALL").groupTitle().padding(.top, 6) }
          }
          ForEach(rest) { card($0) }
          NavigationLink(value: ProjectPlace.settings) {
            HStack {
              Label("Alerts, glasses and cloud threads", systemImage: "slider.horizontal.3")
              Spacer()
              SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .font(.subheadline).foregroundStyle(Theme.secondary).padding(.horizontal, 4).padding(.vertical, 10).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 20).padding(.bottom, 24)
      .animation(.spring(duration: 0.4), value: all.map(\.id))
      .animation(.spring(duration: 0.45), value: onGlasses)
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable { model.loadProjects(); try? await Task.sleep(for: .seconds(0.6)) }
    .safeAreaInset(edge: .bottom) {
      if let to {
        ProjectField(spot: ProjectSpot(to.id), placeholder: "Tell \(to.name) something") {
          // One tap to say it to another one.
          Menu {
            Picker("Who it's for", selection: Binding(get: { to.id }, set: { chosen = $0 })) { ForEach(all) { b in SwiftUI.Text(b.name).tag(b.id) } }
          } label: { ArtView(art: Art.tile(to), width: 32).hitTarget() }
          .accessibilityLabel("Who it's for").accessibilityValue(to.name)
        }
        .bottomBar()
      }
    }
  }

  /// The same is on this page, so the glasses themselves are a line, until they want to see them or are talking to them.
  @ViewBuilder private var mirror: some View {
    let s = model.snapshot, hears = s.screen == .listening || s.screen == .check
    if !hears {
      Button { withAnimation(.spring(duration: 0.4)) { lens.toggle() } } label: {
        HStack(spacing: 10) {
          SwiftUI.Image(systemName: "eyeglasses").foregroundStyle(Theme.accent)
          SwiftUI.Text("On your glasses: \(s.screen.projectView?.spot.map { model.called($0) } ?? "Projects")").lineLimit(1)
          Spacer(minLength: 0)
          SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).rotationEffect(.degrees(lens ? 90 : 0))
        }
        .font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 12).card(16).contentShape(Rectangle())
      }
      .buttonStyle(.plain).accessibilityHint(lens ? "Hides it" : "Shows it here")
    }
    if lens || hears { HudMirror(snap: s, act: model.actions).transition(.opacity.combined(with: .scale(scale: 0.97))).padding(.bottom, 8) }
  }

  /// The glasses show something about projects right now.
  private var onGlasses: Bool {
    guard !model.deaf else { return false }
    let s = model.snapshot
    return switch s.screen {
    case .projects: true
    case .listening, .check: (s.draft?.intent ?? s.listenIntent).project != nil
    default: false
    }
  }

  private var asleep: String? {
    let servers = model.settings.code.targets.filter { $0.backend == .server }
    return !servers.isEmpty && servers.allSatisfy { model.online[$0.id] == false } ? servers.first?.name : nil
  }

  private func card(_ b: ProjectBoard) -> some View {
    let off = model.settings.hiddenProjects.contains(b.id), pinned = model.settings.pinnedProjects.contains(b.id)
    return NavigationLink(value: ProjectPlace.project(b.id)) {
      HStack(spacing: 14) {
        ArtView(art: Art.tile(b), width: 48)
        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline) {
            SwiftUI.Text(b.name).font(.headline).lineLimit(1)
            Spacer(minLength: 8)
            Ago(date: b.at)
          }
          HStack {
            SwiftUI.Text(b.brief()).font(.subheadline).foregroundStyle(b.waiting.first?.tint ?? Theme.secondary).lineLimit(1)
            Spacer(minLength: 8)
            if off { SwiftUI.Image(systemName: "eye.slash").font(.footnote).foregroundStyle(Theme.secondary).accessibilityLabel("Not on your glasses") }
            HStack(spacing: 2) { ForEach(Array(b.dots().enumerated()), id: \.offset) { _, d in ArtView(art: Art.dot(d), width: 20) } }
          }
        }
      }
      .padding(14).contentShape(Rectangle()).card(22)
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button { if pinned { model.settings.pinnedProjects.remove(b.id) } else { model.settings.pinnedProjects.insert(b.id) } } label: { Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") }
      if !off, !model.deaf { Button { model.show(.projects(.one(b.id))) } label: { Label("Show on glasses", systemImage: "eyeglasses") } }
      Button { model.onGlasses(b.id, off) } label: { Label(off ? "Use on my glasses" : "Keep off my glasses", systemImage: off ? "eye" : "eye.slash") }
    }
  }

  @ViewBuilder private var empty: some View {
    let help = model.projectHelp, mac = model.settings.code.targets.contains { $0.backend == .server }
    VStack(spacing: 14) {
      ArtView(art: Art.wires([ThreadLook(topic: .image, style: .needs), ThreadLook(topic: .search, style: .review), ThreadLook(topic: .page, style: .working)], width: 300, height: 130, star: 76)).padding(.top, 8)
      SwiftUI.Text(!mac ? "Your projects, with every thread" : help?.open == true ? "Waiting for the first thread" : "Connect your projects").font(Theme.title(22))
      SwiftUI.Text(!mac ? "Talk to a Claude project from your glasses, see what each of its threads is doing, and hear when one needs you. Your Mac passes it all on, so connect that first."
        : help?.open == true ? "Every project shows up here as soon as one of its threads does something."
        : help == nil ? "Update the helper on your Mac first. Then connect your projects, and every thread tells you when it needs you."
        : "It takes a few steps, and only once. Then every thread, also in the cloud, tells you when it needs you.")
        .font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
      if mac {
        NavigationLink(value: ProjectPlace.setup) { SwiftUI.Text(help?.open == true ? "How it's connected" : "Show me how").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14)
          .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
      } else {
        NavigationLink { MacSetupView() } label: { SwiftUI.Text("Connect my Mac").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14)
          .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
      }
    }
    .padding(18).frame(maxWidth: .infinity).card(22).padding(.top, 8)
  }
}

// MARK: One project

struct ProjectPage: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  var id: String
  private enum Part: String, CaseIterable { case live = "Live", conversation = "Conversation", threads = "Threads", files = "Files" }
  @State private var part = Part.live
  @State private var naming = false
  @State private var name = ""
  @State private var leaving = false
  @Namespace private var pill

  var body: some View {
    Group { if let b = model.board(id) { page(b) } else { gone } }
      .background(Theme.background)
      .navigationTitle("").navigationBarTitleDisplayMode(.inline)
  }

  private var gone: some View {
    ContentUnavailableView("This project isn't here anymore", systemImage: "square.stack.3d.up.slash", description: SwiftUI.Text("It comes back as soon as something happens in it."))
  }

  private func page(_ b: ProjectBoard) -> some View {
    VStack(spacing: 0) {
      // Its name and its parts stay where they are, whatever is below.
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 12) {
          ArtView(art: Art.tile(b), width: 44)
          VStack(alignment: .leading, spacing: 1) {
            SwiftUI.Text(b.name).font(.title2.bold()).lineLimit(2)
            SwiftUI.Text(b.status()).font(.subheadline).foregroundStyle(Theme.secondary)
          }
          Spacer(minLength: 0)
          if b.nameless { Button { name = ""; naming = true } label: { SwiftUI.Text("Name it").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8).background(Theme.surface, in: Capsule()) }.buttonStyle(.plain) }
        }
        parts(b)
      }
      .padding(.horizontal, 20).padding(.bottom, 10)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          switch part {
          case .live: ProjectLive(board: b) { withAnimation(.snappy) { part = .threads } }
          case .conversation: conversation(b)
          case .threads: threads(b)
          case .files: files(b)
          }
        }
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
      }
      .startsAtItsEnd(part == .conversation)
      // Each part scrolls by itself.
      .id(part)
      .scrollDismissesKeyboard(.interactively)
      .refreshable { model.loadProjects(); try? await Task.sleep(for: .seconds(0.6)) }
      .safeAreaInset(edge: .bottom) { ProjectField(spot: ProjectSpot(b.id), placeholder: b.lead.ask.map { $0.tool == nil && !$0.late } == true ? "Answer \(b.name)" : "Talk to \(b.name)").bottomBar() }
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { OpenInClaude(url: b.url) }
      ToolbarItem(placement: .topBarTrailing) {
        if !model.settings.hiddenProjects.contains(b.id) { ShowOnGlasses { model.show(.projects(.one(b.id))) } }
      }
      ToolbarItem(placement: .topBarTrailing) { menu(b) }
    }
    .alert("What should it be called?", isPresented: $naming) {
      TextField("Name", text: $name)
      Button("Save") { model.renameProject(b.id, to: name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
      Button("Cancel", role: .cancel) {}
    } message: { SwiftUI.Text("What you call it out loud. It only changes here, not in the Claude app.") }
    .confirmationDialog("Take \(b.name) off?", isPresented: $leaving, titleVisibility: .visible) {
      Button("Take it off", role: .destructive) { model.forgetProject(b.id); dismiss() }
    } message: { SwiftUI.Text("Nothing changes in the Claude app. It comes back here when something happens in it.") }
  }

  private func menu(_ b: ProjectBoard) -> some View {
    let off = model.settings.hiddenProjects.contains(b.id), pinned = model.settings.pinnedProjects.contains(b.id)
    return Menu {
      Toggle(isOn: Binding(get: { !off }, set: { model.onGlasses(b.id, $0) })) { Label("Use on my glasses", systemImage: "eye") }
      Toggle(isOn: Binding(get: { pinned }, set: { if $0 { model.settings.pinnedProjects.insert(b.id) } else { model.settings.pinnedProjects.remove(b.id) } })) { Label("Pin", systemImage: "pin") }
      Button { name = b.name; naming = true } label: { Label("Rename", systemImage: "pencil") }
      if b.threads.contains(where: { $0.state == .working }) { Button { model.stopThread(ProjectSpot(b.id), quietly: true) } label: { Label("Stop all threads", systemImage: "stop") } }
      Button(role: .destructive) { leaving = true } label: { Label("Take it off", systemImage: "xmark") }
    } label: { SwiftUI.Image(systemName: "ellipsis") }
      .accessibilityLabel("Options for \(b.name)")
  }

  private func parts(_ b: ProjectBoard) -> some View {
    // The project itself can need them too, and that isn't in the list of threads.
    let wait = b.threads.filter { $0.state == .needs }.count
    return HStack(spacing: 0) {
      ForEach(Part.allCases, id: \.self) { p in
        Button { withAnimation(.snappy) { part = p } } label: {
          HStack(spacing: 5) {
            SwiftUI.Text(p.rawValue).lineLimit(1).minimumScaleFactor(0.7)
            if p == .threads, wait > 0 {
              SwiftUI.Text("\(wait)").font(.caption.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 1).background(Theme.accent, in: Capsule()).foregroundStyle(.black)
            }
          }
          .font(.subheadline.weight(.semibold)).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 32)
          .background { if part == p { Capsule().fill(Color(uiColor: .systemGray3)).matchedGeometryEffect(id: "part", in: pill) } }
          .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(part == p ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { SwiftUI.Text(p.rawValue) }
      }
    }
    // All four in one line, so they don't grow with the text, like the system's own.
    .dynamicTypeSize(...DynamicTypeSize.large)
    .padding(3).background(Theme.surface, in: Capsule())
  }

  // MARK: Conversation

  @ViewBuilder private func conversation(_ b: ProjectBoard) -> some View {
    let story = b.story(ProjectBoard.lead)
    if story.isEmpty, b.lead.state != .needs { SwiftUI.Text("Nothing was said since this project was connected. What came before is in the Claude app.").font(.subheadline).foregroundStyle(Theme.secondary) }
    Story(board: b, thread: ProjectBoard.lead, lines: story)
    if b.lead.state == .needs { NeedCard(board: b, thread: b.lead) }
    if !b.ideas.isEmpty { Ideas(board: b) }
  }

  // MARK: Threads

  @State private var opened: Set<ProjectThread.State> = []

  @ViewBuilder private func threads(_ b: ProjectBoard) -> some View {
    if b.threads.isEmpty { SwiftUI.Text("No threads yet. Say what you want done, and \(b.name) starts them.").font(.subheadline).foregroundStyle(Theme.secondary) }
    // Nothing folds away when that's all there is.
    let quiet = b.threads.allSatisfy { [.finished, .idle, .done].contains($0.state) }
    ForEach(ProjectThread.State.allCases, id: \.self) { state in
      let all = b.sorted.filter { $0.state == state }, folds = !quiet && [.finished, .idle, .done].contains(state), title = SwiftUI.Text("\(state.group.uppercased()) · \(all.count)").groupTitle()
      if !all.isEmpty {
        if folds {
          Button { withAnimation(.snappy) { if opened.contains(state) { opened.remove(state) } else { opened.insert(state) } } } label: {
            HStack {
              title
              Spacer()
              SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).rotationEffect(.degrees(opened.contains(state) ? 90 : 0))
            }
            .frame(minHeight: 36).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        } else { title.accessibilityAddTraits(.isHeader) }
        if !folds || opened.contains(state) { ForEach(all) { t in ThreadRow(board: b, thread: t) } }
      }
    }
  }

  // MARK: Files

  @ViewBuilder private func files(_ b: ProjectBoard) -> some View {
    let all = b.files
    if all.isEmpty { SwiftUI.Text("Pages, files and pull requests that the threads make show up here.").font(.subheadline).foregroundStyle(Theme.secondary) } else {
      VStack(spacing: 0) {
        ForEach(Array(all.enumerated()), id: \.offset) { n, f in
          if n > 0 { Divider().padding(.leading, 60) }
          // A file has no address of its own, so it opens in its thread.
          if let url = f.made.url.flatMap(URL.init(string:)) ?? f.thread.url, url.scheme == "https" { Link(destination: url) { file(f.thread, f.made) }.buttonStyle(.plain) } else { file(f.thread, f.made) }
        }
      }
      .card(22)
      SwiftUI.Text("A tap opens them in the Claude app, and pull requests on GitHub.").font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
    }
  }

  private func file(_ t: ProjectThread, _ m: ProjectThread.Made) -> some View {
    HStack(spacing: 14) {
      SwiftUI.Image(systemName: m.title.hasPrefix("Pull request") ? "arrow.triangle.pull" : m.kind == .page ? "macwindow" : m.kind == .file ? "doc.text" : "link").foregroundStyle(Theme.accent).frame(width: 30)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(m.title).font(.body.weight(.medium)).lineLimit(2)
        HStack(spacing: 4) { SwiftUI.Text(t.id == ProjectBoard.lead ? "The project itself" : t.title).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1); SwiftUI.Text("·").foregroundStyle(Theme.secondary); Ago(date: m.at) }
      }
      Spacer(minLength: 0)
      SwiftUI.Image(systemName: "arrow.up.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
    }
    .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
  }
}

/// A thread in a list.
struct ThreadRow: View {
  var board: ProjectBoard
  var thread: ProjectThread

  var body: some View {
    NavigationLink(value: ProjectPlace.thread(ProjectSpot(board.id, thread.id))) {
      HStack(spacing: 14) {
        ThreadCircle(thread, size: 44)
        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            SwiftUI.Text(thread.title).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            if thread.onTheMac { SwiftUI.Image(systemName: "laptopcomputer").font(.footnote).foregroundStyle(Theme.green).accessibilityLabel("On your Mac") }
            Spacer(minLength: 8)
            Ago(date: thread.at)
          }
          SwiftUI.Text(thread.status()).font(.subheadline).foregroundStyle(thread.tint).lineLimit(2).multilineTextAlignment(.leading)
        }
      }
      .padding(14).contentShape(Rectangle()).card(22)
    }
    .buttonStyle(.plain)
  }
}

/// Threads the orchestrator would start.
struct Ideas: View {
  @Environment(AppModel.self) private var model
  var board: ProjectBoard

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SwiftUI.Text("SUGGESTED THREADS").groupTitle()
      VStack(spacing: 0) {
        ForEach(Array(board.ideas.enumerated()), id: \.offset) { n, i in
          if n > 0 { Divider().padding(.leading, 16) }
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              SwiftUI.Text(i.title).font(.body.weight(.medium))
              if !i.note.isEmpty { SwiftUI.Text(i.note).font(.subheadline).foregroundStyle(Theme.secondary) }
            }
            Spacer(minLength: 0)
            Button { model.tellProject(ProjectSpot(board.id), "Start the thread you suggested: “\(i.title)”.", quietly: true) } label: {
              SwiftUI.Image(systemName: "arrow.right").font(.body.weight(.semibold)).frame(width: 44, height: 44).background(Theme.raised, in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("Start \(i.title)")
          }
          .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 8)
        }
      }
      .card(22)
      if board.ideas.count > 1 {
        Button { model.tellProject(ProjectSpot(board.id), "Start all the threads you suggested.", quietly: true) } label: {
          SwiftUI.Text(board.ideas.count == 2 ? "Start both" : "Start all \(board.ideas.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 13).background(.white, in: Capsule())
        }
        .buttonStyle(.plain)
      }
    }
  }
}

// MARK: Live

/// The star with its threads around it, and what needs them right below.
struct ProjectLive: View {
  @Environment(AppModel.self) private var model
  var board: ProjectBoard
  var all: () -> Void

  var body: some View {
    OrbitView(board: board, all: all)
    if board.threads.isEmpty { SwiftUI.Text("No threads yet. Say what you want done, and \(board.name) starts them.").font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
    ForEach(board.waiting.prefix(2)) { NeedCard(board: board, thread: $0, opens: true) }
    // The rest is one tap away, and none of them is only a circle.
    ForEach(board.waiting.dropFirst(2)) { ThreadRow(board: board, thread: $0) }
    replied
    if let t = board.told.last(where: { board.thread($0.from) != nil && board.thread($0.to) != nil }) {
      NavigationLink(value: ProjectPlace.told(board.id)) {
        HStack(spacing: 8) {
          if let from = board.thread(t.from), let to = board.thread(t.to) {
            ThreadCircle(from, size: 26)
            SwiftUI.Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondary)
            ThreadCircle(to, size: 26)
          }
          SwiftUI.Text(plainInline(t.text)).font(.subheadline).foregroundStyle(.primary.opacity(0.85)).lineLimit(1)
          Spacer(minLength: 0)
          SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
      }
      .buttonStyle(.plain).accessibilityHint("Shows what they tell each other")
    }
    if board.waiting.isEmpty {
      if !board.ideas.isEmpty { Ideas(board: board) } else if let last = board.lead.last {
        VStack(alignment: .leading, spacing: 10) {
          HStack { SwiftUI.Text(board.name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent); Spacer(); Ago(date: last.at) }
          MarkdownText(text: last.text, size: 15)
          // What they said to that, so a question doesn't look like it still waits.
          if let mine = board.lead.said.last, mine.you {
            SwiftUI.Text(mine.text).font(.subheadline).lineLimit(4).padding(.horizontal, 14).padding(.vertical, 9)
              .background(Theme.accent.opacity(0.26), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
              .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 40).accessibilityLabel("You: \(mine.text)")
          }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).card(22)
      }
    }
  }

  /// What one of its threads made of what they said here.
  @ViewBuilder private var replied: some View {
    if let t = model.toldProject, t.spot.project == board.id, !t.spot.isLead, t.at.timeIntervalSinceNow > -600, let says = t.answer?.says, let thread = board.thread(t.spot.thread), thread.state != .needs {
      NavigationLink(value: ProjectPlace.thread(t.spot)) {
        HStack(alignment: .top, spacing: 12) {
          ThreadCircle(thread, size: 30)
          VStack(alignment: .leading, spacing: 3) {
            SwiftUI.Text(thread.title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).lineLimit(1)
            SwiftUI.Text(withoutLinks(says, pulls: true)).font(.subheadline).lineLimit(4).multilineTextAlignment(.leading)
          }
          Spacer(minLength: 0)
          SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).card(22).contentShape(Rectangle())
      }
      .buttonStyle(.plain).transition(.opacity)
    }
  }
}

extension View {
  /// A conversation is read from its end, and a short one still begins at the top.
  @ViewBuilder func startsAtItsEnd(_ on: Bool) -> some View {
    if !on { self } else if #available(iOS 18, *) {
      defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .sizeChanges).defaultScrollAnchor(.top, for: .alignment)
    } else { defaultScrollAnchor(.bottom) }
  }
}

struct OrbitView: View {
  var board: ProjectBoard
  var all: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let branches = board.branches(Orbit.most), orbit = Orbit(branches.count)
    GeometryReader { geo in
      let w = geo.size.width
      TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { c in
        let t = reduceMotion ? 0 : c.date.timeIntervalSinceReferenceDate
        ZStack(alignment: .topLeading) {
          Lines(orbit: orbit, ends: branches.map { (look($0), size($0) / 2) }, time: t)
          StarburstView(active: board.lead.state == .working || board.threads.contains { $0.state == .working }, size: 72)
            .position(x: orbit.star.x * w, y: orbit.star.y)
          ForEach(Array(zip(branches, orbit.threads).enumerated()), id: \.offset) { n, at in
            let (b, s) = at, above = orbit.namedAbove(n), sway = Self.sway(n, t)
            // The name takes 38 points above or below it, and the circle stays where its line ends.
            node(b, above: above).position(x: s.x * w + sway.width, y: s.y + sway.height + (above ? -19 : 19))
          }
        }
      }
    }
    .frame(height: orbit.height)
    .accessibilityElement(children: .contain).accessibilityLabel("\(board.name) and its threads")
  }

  /// How far a circle has moved, which is never far.
  static func sway(_ n: Int, _ t: Double) -> CGSize { CGSize(width: 3 * sin(t * 0.7 + Double(n) * 1.9), height: 3 * cos(t * 0.9 + Double(n) * 2.3)) }

  private func size(_ b: ProjectBoard.Branch) -> CGFloat { switch b { case .thread(let t): t.state == .needs ? 80 : 62; case .rest: 56 } }

  private func look(_ b: ProjectBoard.Branch) -> ThreadLook {
    switch b { case .thread(let t): ThreadLook(t); case .rest(let r): r.first.map { ThreadLook($0) } ?? ThreadLook(topic: nil, style: .idle) }
  }

  @ViewBuilder private func node(_ b: ProjectBoard.Branch, above: Bool) -> some View {
    switch b {
    case .thread(let t):
      let big = t.state == .needs
      NavigationLink(value: ProjectPlace.thread(ProjectSpot(board.id, t.id))) {
        VStack(spacing: 4) {
          if above { name(t.title, big, above) }
          ThreadCircle(t, size: size(b))
          if !above { name(t.title, big, above) }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.xLarge)
      .accessibilityLabel(t.title).accessibilityValue(t.status())
    case .rest(let r):
      Button(action: all) {
        VStack(spacing: 4) {
          if above { name("More threads", false, above) }
          SwiftUI.Text("+\(r.count)").font(.headline).frame(width: size(b), height: size(b)).background(Theme.raised, in: Circle())
          if !above { name("More threads", false, above) }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
  }

  private func name(_ s: String, _ big: Bool, _ above: Bool) -> some View {
    SwiftUI.Text(s).font(.footnote.weight(big ? .semibold : .medium)).foregroundStyle(big ? .white : .white.opacity(0.85)).lineLimit(2).multilineTextAlignment(.center)
      .frame(width: 112, height: 34, alignment: above ? .bottom : .top)
  }

  /// From the star to each thread. Light runs to the star from what needs them, and from the star to what's working.
  private struct Lines: View {
    var orbit: Orbit
    /// How each of them looks, and where its circle begins.
    var ends: [(look: ThreadLook, radius: CGFloat)]
    var time: Double

    var body: some View {
      Canvas { gc, size in
        let star = CGPoint(x: orbit.star.x * size.width, y: orbit.star.y)
        gc.fill(Path(ellipseIn: CGRect(x: star.x - 90, y: star.y - 90, width: 180, height: 180)),
                with: .radialGradient(Gradient(colors: [Theme.accent.opacity(0.42 + 0.08 * sin(time * 1.6)), Theme.accent.opacity(0)]), center: star, startRadius: 0, endRadius: 90))
        for (n, (s, end)) in zip(orbit.threads, ends).enumerated() {
          let look = end.look, sway = OrbitView.sway(n, time), middle = CGPoint(x: s.x * size.width + sway.width, y: s.y + sway.height)
          // To the edge of its circle, so nothing shows through the ring.
          let far = max(1, hypot(middle.x - star.x, middle.y - star.y)), part = max(0, far - end.radius) / far
          let to = CGPoint(x: star.x + (middle.x - star.x) * part, y: star.y + (middle.y - star.y) * part), you = look.style == .needs || look.style == .stopped, c = color(look.color)
          var p = Path()
          p.move(to: star)
          p.addLine(to: to)
          gc.stroke(p, with: .color(c.opacity(you ? 0.9 : 0.5)), style: StrokeStyle(lineWidth: you ? 2.5 : 2, lineCap: .round, dash: look.style == .idle ? [2, 7] : []))
          guard time > 0, you || look.style == .working else { continue }
          let way = ((time * (you ? 0.55 : 0.35) + Double(n) * 0.37).truncatingRemainder(dividingBy: 1)), k = you ? 1 - way : way
          let at = CGPoint(x: star.x + (to.x - star.x) * k, y: star.y + (to.y - star.y) * k), light = min(1, 4 * min(way, 1 - way))
          gc.fill(Path(ellipseIn: CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18)), with: .radialGradient(Gradient(colors: [c.opacity(0.7 * light), c.opacity(0)]), center: at, startRadius: 0, endRadius: 9))
          gc.fill(Path(ellipseIn: CGRect(x: at.x - 3, y: at.y - 3, width: 6, height: 6)), with: .color(.white.opacity(light)))
        }
      }
      .accessibilityHidden(true)
    }

    private func color(_ hex: UInt32) -> Color { Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
  }
}
