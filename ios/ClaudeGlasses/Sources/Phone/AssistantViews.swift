import ClaudeKit
import SwiftUI

/// Assistant on the phone: start it, follow the board, and find what it wrote.
struct AssistantSection: View {
  @Environment(AppModel.self) private var model
  @State private var confirming = false
  private var about: Binding<String> { Binding(get: { model.drafts["assistant"] ?? "" }, set: { model.drafts["assistant"] = $0 }) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if model.assisting != nil { liveCard } else { startCard }
      ForEach(model.runs.filter { $0.mode == .assistant }) { RunCard(run: $0) }
      if !model.library.notes.isEmpty {
        HStack {
          SwiftUI.Text("Notes").font(Theme.title(22))
          Spacer()
          if !model.library.memory.nodes.isEmpty {
            NavigationLink { MemoryView() } label: { Label("Memory", systemImage: "point.3.connected.trianglepath.dotted") }
              .font(.footnote.weight(.semibold)).tint(Theme.accent)
          }
        }
        ForEach(model.library.notes.prefix(5)) { note in
          NavigationLink { NoteView(note: note) } label: {
            NoteRow(note: note).padding(14).card(16)
          }
          .buttonStyle(.plain)
        }
        if model.library.notes.count > 5 {
          NavigationLink { NotesView() } label: { SwiftUI.Text("All notes (\(model.library.notes.count))").hitTarget() }
            .font(.footnote.weight(.semibold)).tint(Theme.accent)
        }
      }
    }
  }

  private var startCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 16) {
        ModeMark(mode: .assistant, size: 64)
        VStack(alignment: .leading, spacing: 4) {
          SwiftUI.Text("I'll follow along, keep the notes, and nudge you when there's something worth saying.")
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
      }
      TextField("What are you working on? (optional)", text: about)
        .padding(12).background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
      Button { model.startAssistant(about: about.wrappedValue.isEmpty ? nil : about.wrappedValue); about.wrappedValue = "" } label: {
        SwiftUI.Text("Start").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14)
          .background(model.deaf ? Theme.raised : Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
      .disabled(model.deaf)
      if model.deaf { Label("Put your glasses on first. Assistant listens through them.", systemImage: "eyeglasses").font(.footnote).foregroundStyle(.orange) }
      SwiftUI.Text("With other people around, let them know first: recording rules vary by place. Words go to Claude to keep the board. Only the notes are saved on this iPhone, never what was said.")
        .font(.caption).foregroundStyle(Theme.secondary)
    }
    .padding(16)
    .card()
  }

  private var liveCard: some View {
    let p = model.assistant ?? AssistantPanel()
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(p.checkingIn ? "Paused" : model.deaf ? "Can't hear. Glasses aren't connected" : "Listening",
              systemImage: p.checkingIn ? "pause.circle" : model.deaf ? "exclamationmark.triangle.fill" : "waveform")
          .symbolEffect(.variableColor.iterative, isActive: !p.checkingIn && !model.deaf).foregroundStyle(model.deaf && !p.checkingIn ? .orange : Theme.accent)
        Spacer()
        SwiftUI.Text("\(p.minutes) min").foregroundStyle(Theme.secondary)
      }
      .font(.footnote.weight(.semibold))
      if p.board.markdown.isEmpty {
        SwiftUI.Text("Your board fills in as you talk.").font(.footnote).foregroundStyle(Theme.secondary)
      } else {
        MarkdownText(text: p.board.markdown, size: 15)
      }
      if p.checkingIn { SwiftUI.Text(GlassesScreens.paused(p).detail).font(.footnote).foregroundStyle(Theme.secondary) }
      if let problem = p.problem { SwiftUI.Text(problem).font(.caption).foregroundStyle(.orange) }
      HStack {
        if p.checkingIn { Button("Resume") { model.keepGoing() }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black) }
        else { Button { model.pauseAssistant() } label: { SwiftUI.Image(systemName: "pause.fill") }.buttonStyle(.bordered).accessibilityLabel("Pause") }
        Button("Wrap up") { model.wrapUp() }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black).disabled(p.writing)
        Spacer()
        Button("Discard", role: .destructive) { confirming = true }.buttonStyle(.bordered)
          .confirmationDialog("Discard this session?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { model.discardAssistant() }
          } message: { SwiftUI.Text("The notes so far will be deleted.") }
      }
    }
    .padding(16)
    .card()
  }
}

struct NoteRow: View {
  var note: SavedNote
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      SwiftUI.Text(note.title).font(.subheadline.weight(.semibold))
      SwiftUI.Text(note.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Every note, to look through and tidy up.
struct NotesView: View {
  @Environment(AppModel.self) private var model
  @State private var search = ""
  @State private var deleting: SavedNote?

  private var found: [SavedNote] {
    search.isEmpty ? model.library.notes : model.library.notes.filter { ($0.title + " " + $0.text).localizedCaseInsensitiveContains(search) }
  }

  var body: some View {
    List {
      ForEach(found) { note in
        NavigationLink { NoteView(note: note) } label: { NoteRow(note: note) }
          .swipeActions { Button("Delete") { deleting = note }.tint(Color.red) }
      }
    }
    .overlay { if found.isEmpty { ContentUnavailableView.search(text: search) } }
    .searchable(text: $search)
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Notes").navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Delete this note?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
      Button("Delete Note", role: .destructive) { if let d = deleting { model.deleteNote(d.id) }; deleting = nil }
    }
  }
}

struct NoteView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var confirming = false
  var note: SavedNote

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        MarkdownText(text: note.text).textSelection(.enabled)
        SwiftUI.Text("What next?").font(Theme.title(20))
        handoff(.slides, "Make slides", "rectangle.on.rectangle", "Make a presentation from these notes: \(note.title)")
        handoff(.document, "Make a doc", "doc.text", "Write this up as a document: \(note.title)")
        if model.hasComputer { handoff(.cowork, "Open in Cowork", "macwindow", "Help me work on this: \(note.title)") }
        handoff(.agent, "Give it to an agent", "wand.and.stars", "Take care of the to-dos in these notes: \(note.title)")
        SwiftUI.Text(!model.hasComputer
          ? "An agent makes the file. To use Cowork with your own Claude account, connect your Mac in Settings, My Mac."
          : "Slides and docs start a Cowork session in the Claude app on your Mac. Your glasses ask before it's sent. If the Mac is asleep or locked, an agent makes the file.")
          .font(.footnote).foregroundStyle(Theme.secondary)
      }
      .padding(20)
    }
    .background(Theme.background)
    .navigationTitle(note.title).navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        ShareLink(item: note.text)
        Button(role: .destructive) { confirming = true } label: { SwiftUI.Image(systemName: "trash") }
          .accessibilityLabel("Delete note")
          .confirmationDialog("Delete this note?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete Note", role: .destructive) { model.deleteNote(note.id); dismiss() }
          }
      }
    }
  }

  private func handoff(_ h: Handoff, _ title: String, _ icon: String, _ request: String) -> some View {
    Button { model.make(h, request, from: note); dismiss() } label: {
      Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
  }
}

/// Everything Claude remembers, as a map and a list, and ways to bring more in. Tap anything to change or forget it.
struct MemoryView: View {
  @Environment(AppModel.self) private var model
  @State private var picked: String?
  @State private var confirming = false
  @State private var draft = ""

  private var graph: MemoryGraph { model.library.memory }

  var body: some View {
    List {
      if !model.memoryOffers.isEmpty { Section { MemoryOffersCard().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) } }
      if !graph.arrived.isEmpty { Section { MemoryArrivedCard().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) } }
      Section {
        HStack {
          TextField("Something to remember", text: $draft, axis: .vertical).lineLimit(1...4)
          Button("Add", action: add).buttonStyle(.borderless).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      } footer: {
        SwiftUI.Text("Or say “Claude, remember that…” or “Claude, forget…” any time.")
      }
      if graph.nodes.isEmpty { BringInMemory() } else { things; BringInMemory() }
      if model.hasComputer { ShareMemoryRow() }
      if !graph.nodes.isEmpty {
        Section {
          ShareLink(item: MemoryCopy(text: MemoryText.write(graph)), preview: SharePreview("Claude memory")) { Label("Save a copy", systemImage: "square.and.arrow.up") }
          Button("Forget everything and delete all notes", role: .destructive) { confirming = true }
        } footer: {
          SwiftUI.Text("Memory is left out of iPhone backups, so a copy is the only way to get it back on a new iPhone. The copy isn't encrypted.")
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Memory").navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Delete every note and memory from this iPhone?", isPresented: $confirming, titleVisibility: .visible) {
      Button("Delete all", role: .destructive) { model.forgetEverything() }
    } message: {
      if model.settings.saveMemory { SwiftUI.Text("It also turns off Keep in step every day, so Claude doesn't bring it all back. \(AppModel.stopTask)") }
    }
    .sheet(isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } })) {
      if let node = graph.nodes.first(where: { $0.id == picked }) { MemoryDetail(node: node).presentationDetents([.medium, .large]) }
    }
  }

  private func add() {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.isEmpty, model.bringIn([.init(kind: .fact, name: "", note: text)]) != nil { draft = "" }
  }

  @ViewBuilder private var things: some View {
    Section {
      MemoryMap(graph: graph, picked: $picked).frame(height: 300).listRowInsets(EdgeInsets()).listRowBackground(Color.black.opacity(0.3))
    } footer: {
      SwiftUI.Text((model.settings.shareMemory ? "Kept on this iPhone, with a copy on your computer." : "Kept only on this iPhone.") + " What relates to a question goes to Claude along with it.")
    }
    ForEach(MemoryNode.Kind.allCases, id: \.self) { kind in
      let nodes = graph.nodes.filter { $0.kind == kind }
      if !nodes.isEmpty {
        Section(MemoryMap.title(kind)) {
          ForEach(nodes) { n in
            Button { picked = n.id } label: { VStack(alignment: .leading, spacing: 2) {
              SwiftUI.Text(n.isSentence ? n.note : n.name).font(.subheadline.weight(.semibold)).strikethrough(n.done != nil)
              let more = [n.isSentence || n.note.isEmpty ? nil : n.note, n.due.map { "Due \($0)" }].compactMap { $0 }.joined(separator: " · ")
              if !more.isEmpty { SwiftUI.Text(more).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .swipeActions { Button("Forget", role: .destructive) { model.forget(n.id) } }
            .swipeActions(edge: .leading) { if n.kind == .todo { Button(n.done == nil ? "Done" : "Reopen") { model.setDone(n.id, n.done == nil) }.tint(Theme.green) } }
          }
        }
      }
    }
  }
}

struct MemoryMap: View {
  var graph: MemoryGraph
  @Binding var picked: String?

  static func title(_ k: MemoryNode.Kind) -> String {
    switch k {
    case .person: "People"
    case .project: "Projects"
    case .decision: "Decisions"
    case .todo: "To-dos"
    case .fact: "Good to know"
    }
  }

  static func color(_ k: MemoryNode.Kind) -> Color {
    switch k {
    case .person: Theme.accent
    case .project: Theme.sky
    case .decision: Theme.green
    case .todo: .yellow
    case .fact: Theme.ice
    }
  }

  /// The newest ones, spread on a golden-angle spiral with the most connected in the middle.
  private func layout(_ size: CGSize) -> [(MemoryNode, CGPoint)] {
    let nodes = graph.nodes.sorted { $0.updated > $1.updated }.prefix(28).sorted { graph.linked(to: $0.id).count > graph.linked(to: $1.id).count }
    let r = min(size.width, size.height) / 2 - 34
    return nodes.enumerated().map { i, n in
      let d = nodes.count < 2 ? 0 : r * sqrt(Double(i) / Double(nodes.count - 1))
      let a = Double(i) * 2.39996
      return (n, CGPoint(x: size.width / 2 + cos(a) * d * 1.15, y: size.height / 2 + sin(a) * d))
    }
  }

  var body: some View {
    GeometryReader { geo in
      let places = layout(geo.size)
      let at = Dictionary(places.map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
      ZStack {
        Canvas { ctx, _ in
          for l in graph.links {
            guard let a = at[l.from], let b = at[l.to] else { continue }
            var p = Path()
            p.move(to: a)
            p.addLine(to: b)
            let on = picked == l.from || picked == l.to
            ctx.stroke(p, with: .color(.white.opacity(on ? 0.7 : 0.18)), lineWidth: on ? 1.5 : 1)
          }
        }
        ForEach(places, id: \.0.id) { node, point in
          VStack(spacing: 3) {
            Circle().fill(Self.color(node.kind)).frame(width: picked == node.id ? 18 : 12, height: picked == node.id ? 18 : 12)
              .shadow(color: Self.color(node.kind).opacity(0.8), radius: picked == node.id ? 10 : 4)
            SwiftUI.Text(node.name).font(.system(size: 9, weight: .medium)).lineLimit(1).frame(maxWidth: 80)
          }
          .position(point)
          .onTapGesture { withAnimation(.spring(duration: 0.3)) { picked = node.id } }
        }
      }
    }
    .accessibilityHidden(true)
  }
}
