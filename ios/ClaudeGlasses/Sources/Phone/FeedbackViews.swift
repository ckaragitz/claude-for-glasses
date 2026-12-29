import ClaudeKit
import SwiftUI

// Bugs and ideas about this app, on the iPhone: everything they've told Claude, and exactly what goes on GitHub.

/// The words everyone can read, the way they'll stand there.
struct FeedbackBody: View {
  var text: FeedbackText
  var body: some View {
    SwiftUI.Text(text.title).font(.headline)
    ForEach(Array(text.parts.enumerated()), id: \.offset) { _, part in
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(part.head).font(.caption).foregroundStyle(Theme.secondary)
        SwiftUI.Text(part.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

struct FeedbackView: View {
  @Environment(AppModel.self) private var model
  @State private var kind = FeedbackKind.bug
  private var words: Binding<String> { Binding(get: { model.drafts["feedback"] ?? "" }, set: { model.drafts["feedback"] = $0 }) }

  var body: some View {
    let all = model.reports.filter { !$0.isEmpty }, open = all.filter { $0.stage != .posted }, done = all.filter { $0.stage == .posted }
    List {
      Section {
        Picker("Kind", selection: $kind) {
          SwiftUI.Text("A bug").tag(FeedbackKind.bug)
          SwiftUI.Text("An idea").tag(FeedbackKind.idea)
        }
        .pickerStyle(.segmented)
        TextField(kind == .bug ? "What went wrong?" : "What's your idea?", text: words, axis: .vertical).lineLimit(2...6)
        Button("Write it up") {
          let text = words.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
          words.wrappedValue = ""
          model.newReport(kind, text)
        }
        .disabled(words.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      } footer: {
        SwiftUI.Text("On the glasses, say “Claude, I found a bug” or “Claude, I have an idea” on any screen. Claude writes a short report and leaves out what's private. You read it first, and nothing goes out until you say so. Then everyone can read it on GitHub, where the people who make this app work from.")
      }
      if !open.isEmpty { Section("Not on GitHub yet") { ForEach(open) { row($0) }.onDelete { delete($0, of: open) } } }
      if !done.isEmpty { Section("Logged") { ForEach(done) { row($0) }.onDelete { delete($0, of: done) } } }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Feedback").navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ r: FeedbackReport) -> some View {
    NavigationLink { FeedbackDetail(id: r.id) } label: {
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(r.title).font(.body.weight(.semibold)).lineLimit(2)
        SwiftUI.Text(FeedbackDetail.state(model.panel(for: r))).font(.footnote).foregroundStyle(r.needsYou ? Theme.accent : Theme.secondary)
      }
    }
  }

  private func delete(_ at: IndexSet, of list: [FeedbackReport]) { at.map { list[$0].id }.forEach { model.removeReport($0) } }
}

/// One report, with everything there is to do about it.
struct FeedbackDetail: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  let id: String
  private var reply: Binding<String> { Binding(get: { model.drafts["feedback.\(id)"] ?? "" }, set: { model.drafts["feedback.\(id)"] = $0 }) }

  static func state(_ p: FeedbackPanel) -> String {
    let r = p.report
    switch r.stage {
    case .sorting, .telling: return "Waiting for you"
    case .asking: return "Claude has a question"
    case .ready: return "Ready to read"
    case .writing where !r.isParked: return "Claude is writing it up"
    default: return r.byHand ? "For you to log" : p.outcome.0
    }
  }

  var body: some View {
    List { if let r = model.report(id) { content(r) } }
      .scrollContentBackground(.hidden).background(Theme.background)
      .navigationTitle(model.report(id)?.name ?? "Feedback").navigationBarTitleDisplayMode(.inline)
      // It was dropped on the glasses.
      .onChange(of: model.report(id) == nil) { _, gone in if gone { dismiss() } }
  }

  @ViewBuilder private func content(_ r: FeedbackReport) -> some View {
    let p = model.panel(for: r)
    switch r.stage {
    case .sorting:
      said(r)
      Section {
        Button("Yes, write it up") { model.aboutThisApp(id) }
        Button("No", role: .destructive) { model.removeReport(id) }
      } header: {
        SwiftUI.Text("Is this about the glasses app?")
      } footer: {
        SwiftUI.Text("“No” takes it off this list. Tell the job it's for yourself.")
      }
    case .telling:
      if !r.said.isEmpty { said(r) }
      Section(r.opening) { field(r, "In your own words", "Write it up") }
    case .writing where r.isParked:
      said(r)
      Section {
        Button("Try again") { model.tryAgain(id) }
      } footer: {
        SwiftUI.Text("\(r.problem ?? "Nobody could write it up.") I'll try again when I can, and you read it before anything goes out.")
      }
    case .writing:
      said(r)
      Section { HStack(spacing: 10) { ProgressView(); SwiftUI.Text("Writing it up, and leaving out what's private").foregroundStyle(Theme.secondary) } }
    case .asking:
      Section(r.question?.text ?? "") {
        ForEach(r.question?.options ?? [], id: \.self) { o in Button(o) { model.typed(o, about: r) } }
        field(r, "Or type an answer", "Send")
        Button("Skip") { model.typed("", about: r) }
      }
      said(r)
    case .ready:
      exact(r, "This is all of it. Anyone in the world can read it there, and nothing else goes out.")
      Section { Button { model.approve(r, turn: r.turn) } label: { Label("Log it on GitHub", systemImage: "checkmark") } }
      Section("What should be different?") { field(r, "Leave out the part about…", "Change it") }
    case .approved:
      exact(r, r.byHand ? r.problem : [p.outcome.1, r.problem].compactMap { $0 }.joined(separator: " "))
      Section {
        if r.opened {
          Button("I logged it") { model.loggedByHand(id, true) }
          Button("I didn't") { model.loggedByHand(id, false) }
        } else {
          if r.byHand, let page = r.text.flatMap(FeedbackPost.page) {
            Button { model.openedOnGitHub(id); openURL(page) } label: { Label("Log it on GitHub yourself", systemImage: "safari") }
          }
          if p.computer != nil { Button("Try again") { model.tryAgain(id) } }
        }
      } footer: {
        if r.opened { SwiftUI.Text("Did you press the button there? If not, I can still log it for you.") }
        else if r.byHand { SwiftUI.Text("GitHub opens with the report filled in. You need an account there, and it's logged under your name.") }
      }
    case .posted:
      exact(r, nil)
      if let link = r.link.flatMap(URL.init(string:)), link.scheme == "https", link.host() == "github.com" {
        Section { Button { openURL(link) } label: { Label(r.number.map { "See #\($0) on GitHub" } ?? "See it on GitHub", systemImage: "safari") } }
      }
    case .held:
      said(r)
      Section { SwiftUI.Text("This may be about security. A public page would tell everyone before it's fixed, so it stays on this iPhone. Tell the people who make this app directly, and not in an issue.").font(.subheadline) }
    }
    Section {
      if r.needsYou, !r.byHand, !model.deaf { Button("Show on the glasses") { model.showOnGlasses(id) } }
      Button("Delete", role: .destructive) { model.removeReport(id) }
    } footer: {
      if r.stage == .posted { SwiftUI.Text("Deleting takes it off this list. It stays on GitHub.") }
    }
  }

  private func exact(_ r: FeedbackReport, _ more: String?) -> some View {
    Section {
      if let t = r.text { FeedbackBody(text: t) }
    } header: {
      SwiftUI.Text(r.stage == .posted ? "On GitHub" : "Goes on GitHub")
    } footer: {
      if let more { SwiftUI.Text(more) }
    }
  }

  /// Their own words, which stay here.
  private func said(_ r: FeedbackReport) -> some View {
    Section {
      ForEach(Array(r.said.enumerated()), id: \.offset) { _, s in SwiftUI.Text("“\(s)”").font(.subheadline) }
    } header: {
      SwiftUI.Text("What you said")
    } footer: {
      SwiftUI.Text("This stays on your iPhone. Only Claude gets it, to write the report.")
    }
  }

  @ViewBuilder private func field(_ r: FeedbackReport, _ hint: String, _ button: String) -> some View {
    TextField(hint, text: reply, axis: .vertical).lineLimit(1...5)
    Button(button) {
      let text = reply.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
      reply.wrappedValue = ""
      guard !text.isEmpty else { return }
      model.typed(text, about: r)
    }
    .disabled(reply.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
}
