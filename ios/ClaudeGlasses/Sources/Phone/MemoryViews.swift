import ClaudeKit
import CoreTransferable
import SwiftUI
import UIKit

// Memory's screens for getting things in: from Claude's own memory, from their computer, or typed. Everything that comes
// from elsewhere is shown first, and one tap keeps all of it. What's saved without asking is shown after, with an undo.

/// What Claude on their computer sent, on the home screen and at the top of Memory.
struct MemoryOffersCard: View {
  @Environment(AppModel.self) private var model
  /// What they're looking through. It stays as it is while more comes in.
  @State private var looking: [MemoryOffer]?

  var body: some View {
    let offers = model.memoryOffers, changes = offers.filter { $0.was != nil }.count, near = offers.filter { $0.was == nil && $0.near != nil }.count
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ModeMark(mode: .assistant, active: true, size: 30)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(offers.count == 1 ? "One thing to remember" : "\(offers.count) things to remember").font(.headline)
          SwiftUI.Text("From Claude on your computer" + (changes == 0 ? "" : changes == 1 ? " · 1 changes something" : " · \(changes) change something")
            + (near == 0 ? "" : " · \(near) may not fit")).font(.caption).foregroundStyle(Theme.accent)
        }
      }
      SwiftUI.Text(offers.prefix(3).map(\.fact.entry.name).joined(separator: ", ") + (offers.count > 3 ? "…" : "")).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
      HStack {
        Button(offers.count == 1 ? "Keep" : "Keep all") { model.settleOffers(offers) }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
        Button("Look first") { looking = offers }.buttonStyle(.bordered)
      }
    }
    .padding(14)
    .card()
    .sheet(isPresented: Binding(get: { looking != nil }, set: { if !$0 { looking = nil } })) {
      if let shown = looking {
        MemoryReview(news: shown.map { .init(entry: $0.fact.entry, was: $0.was, near: $0.near) }) { kept in
          model.settleOffers(shown, keeping: Set(kept.map { shown[$0].id }))
        }
      }
    }
  }
}

/// What was saved without asking, on the home screen and at the top of Memory, until they've seen it.
struct MemoryArrivedCard: View {
  @Environment(AppModel.self) private var model
  @State private var looking = false

  var body: some View {
    let new = model.library.memory.arrived, changes = new.filter(\.changed).count
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ModeMark(mode: .assistant, active: true, size: 30)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(new.count == 1 ? "Claude added one thing" : "Claude added \(new.count) things").font(.headline)
          SwiftUI.Text("Saved to your memory" + (changes == 0 ? "" : changes == 1 ? " · 1 changed something" : " · \(changes) changed something")).font(.caption).foregroundStyle(Theme.accent)
        }
      }
      SwiftUI.Text(new.prefix(3).map(\.node.name).joined(separator: ", ") + (new.count > 3 ? "…" : "")).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
      HStack {
        Button("OK") { model.lookedAtMemory() }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
        Button("Look") { looking = true }.buttonStyle(.bordered)
      }
    }
    .padding(14)
    .card()
    .sheet(isPresented: $looking) { MemoryArrivedList() }
  }
}

/// Everything that was saved without asking, each with an undo.
struct MemoryArrivedList: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let new = model.library.memory.arrived
    NavigationStack {
      List {
        Section {
          ForEach(new) { a in
            HStack(alignment: .top, spacing: 12) {
              MemoryWords(name: a.node.isSentence && a.added == nil ? "" : a.node.name, note: a.added ?? a.node.note, was: a.changed ? a.was : nil)
              Spacer(minLength: 0)
              Button("Undo") { model.takeBack([a.id]) }.buttonStyle(.bordered).controlSize(.small)
            }
          }
        } footer: {
          SwiftUI.Text("What you undo doesn't come back by itself.")
        }
        if new.count > 1 { Section { Button("Undo all", role: .destructive) { model.takeBack(new.map(\.id)) } } }
      }
      .scrollContentBackground(.hidden).background(Theme.background)
      .navigationTitle("Added by Claude").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.lookedAtMemory(); dismiss() } } }
      // With the last one taken back there's nothing left to look at.
      .onChange(of: new.isEmpty) { _, none in if none { dismiss() } }
    }
  }
}

/// One thing to remember, and what it stands in for.
struct MemoryWords: View {
  var name: String
  var note: String
  var was: String?
  var near: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !name.isEmpty { SwiftUI.Text(name).font(.subheadline.weight(.semibold)) }
      if !note.isEmpty { SwiftUI.Text(note).font(.footnote).foregroundStyle(name.isEmpty ? Color.primary : Theme.secondary) }
      if let was, !was.isEmpty { SwiftUI.Text("Instead of: \(was)").font(.footnote).foregroundStyle(.orange) }
      if let near, !near.isEmpty { SwiftUI.Text("Does it fit with this? \(near)").font(.footnote).foregroundStyle(.orange) }
    }
  }
}

/// Things from elsewhere, before they're kept. All of them are on to start with.
struct MemoryReview: View {
  @Environment(\.dismiss) private var dismiss
  var news: [MemoryGraph.News]
  /// The ones they kept, by their place in the list. The rest is dropped.
  var keep: ([Int]) -> Void
  @State private var off: Set<Int> = []

  /// What changes something they already have comes first, then what may not fit with it.
  private var order: [Int] {
    let rank = news.map { $0.was != nil ? 0 : $0.near != nil ? 1 : 2 }
    return (0...2).flatMap { r in news.indices.filter { rank[$0] == r } }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(order, id: \.self) { i in row(i) }
        } footer: {
          SwiftUI.Text("Tap one to leave it out. You can change or forget any of them later.")
        }
      }
      .scrollContentBackground(.hidden).background(Theme.background)
      .navigationTitle(news.count == 1 ? "One new thing" : "\(news.count) new things").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
      .safeAreaInset(edge: .bottom) {
        let kept = news.indices.filter { !off.contains($0) }
        Button { keep(kept); dismiss() } label: {
          SwiftUI.Text(kept.isEmpty ? "Drop all" : off.isEmpty ? "Keep all" : "Keep \(kept.count), drop \(off.count)").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
        .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
      }
    }
  }

  private func row(_ i: Int) -> some View {
    let n = news[i], on = !off.contains(i)
    return Button { if on { off.insert(i) } else { off.remove(i) } } label: {
      HStack(alignment: .top, spacing: 12) {
        SwiftUI.Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? MemoryMap.color(n.entry.kind) : Theme.secondary)
        MemoryWords(name: n.entry.name, note: n.entry.note, was: n.was, near: n.near).opacity(on ? 1 : 0.5)
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// Gets what Claude already knows about them: from the Claude app on their Mac, or by asking it on this iPhone.
struct BringInMemory: View {
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @State private var asking = false
  @State private var said: String?
  @State private var news: [MemoryGraph.News] = []
  @State private var reviewing = false
  @State private var back: (() -> Void)?

  var body: some View {
    Section {
      if model.hasComputer {
        Button {
          asking = true
          said = nil
          Task { said = await model.askMacForMemory(); asking = false }
        } label: { Label(asking ? "Asking your Mac…" : "Get it from my Mac", systemImage: "laptopcomputer.and.arrow.down") }
        .disabled(asking)
      }
      Button {
        UIPasteboard.general.string = MemoryText.ask
        said = "The question is copied too, in case it isn't filled in. Copy Claude's answer, then come back and tap Paste."
        openURL(Self.chat)
      } label: { Label("Ask Claude on this iPhone", systemImage: "bubble.left.and.text.bubble.right") }
      HStack {
        Label("Then paste the answer", systemImage: "doc.on.clipboard")
        Spacer()
        PasteButton(payloadType: String.self) { got in
          let text = got.joined(separator: "\n")
          Task { @MainActor in read(text) }
        }
        .labelStyle(.titleOnly).tint(Theme.accent)
      }
      // On one row, because a section would hand it to every row.
      .sheet(isPresented: $reviewing) { review }
      if let said { SwiftUI.Text(said).font(.footnote).foregroundStyle(Theme.secondary) }
      if let back { Button("Undo", systemImage: "arrow.uturn.backward") { back(); self.back = nil; said = nil } }
    } header: {
      SwiftUI.Text("Bring in what Claude knows")
    } footer: {
      SwiftUI.Text("Only a chat in the Claude app can read what Claude remembers about you, so it writes that out for this app. You see everything before it's kept. A copy you saved here can be pasted too.")
    }
  }

  private var review: some View {
    MemoryReview(news: news) { kept in
      guard !kept.isEmpty else { said = "Nothing was added."; return }
      back = model.bringIn(kept.map { news[$0].entry })
      said = back == nil ? "That couldn't be saved on this iPhone." : kept.count == 1 ? "Added one thing." : "Added \(kept.count) things."
    }
  }

  private static let chat: URL = {
    var c = URLComponents(string: "https://claude.ai/new")!
    c.queryItems = [URLQueryItem(name: "q", value: MemoryText.ask)]
    return c.url!
  }()

  private func read(_ text: String) {
    back = nil
    let all = MemoryText.read(text)
    news = model.library.memory.news(in: all)
    if !news.isEmpty { said = nil; reviewing = true }
    else { said = text == MemoryText.ask || all.isEmpty ? "That isn't Claude's answer yet. Copy the answer, then tap Paste." : "You have all of that already." }
  }
}

/// Lets Claude on their own computer look things up.
struct ShareMemoryRow: View {
  @Environment(AppModel.self) private var model
  @State private var said: String?
  @State private var next: String?
  @State private var working = false

  var body: some View {
    Section {
      Toggle(isOn: Binding(get: { model.settings.shareMemory }, set: { on in
        working = true
        next = nil
        Task { said = await model.shareMemory(on); working = false }
      })) { Label("Use on my computer", systemImage: "laptopcomputer") }
        .disabled(working)
      if let said { SwiftUI.Text(said).font(.footnote).foregroundStyle(.orange) }
    } footer: {
      SwiftUI.Text(model.settings.shareMemory
        ? "The Claude app and Claude Code there can look things up in a copy of this. It's on your computer only while this is on."
        : "Then the Claude app and Claude Code there know what's here too. Your computer keeps a copy while this is on.")
    }
    // After Forget everything, what was said here before doesn't hold any more.
    .onChange(of: model.settings.memoryCleared) { said = nil; next = nil }
    Section {
      Toggle(isOn: Binding(get: { model.settings.saveMemory }, set: { step($0) })) { Label("Keep in step every day", systemImage: "arrow.triangle.2.circlepath") }
        .disabled(working)
      if let next { SwiftUI.Text(next).font(.footnote).foregroundStyle(.orange) }
      // After what to do now, so it isn't taken for the next step.
      if model.settings.saveMemory { Button("Set it up again on my Mac") { step(true) }.disabled(working) }
    } footer: {
      SwiftUI.Text(model.settings.saveMemory
        ? "Every morning, a task in the Claude app compares what Claude remembers with what's here, both ways. What's new is saved right away. You see it here, and can undo it. Everything else Claude sends waits for your yes. Your Mac has to be awake then, with the Claude app open."
        : "A task in the Claude app can compare what Claude remembers with what's here every morning, and add what's missing on either side.")
    }
  }

  private func step(_ on: Bool) {
    working = true
    said = nil
    next = nil
    Task { next = await model.keepInStep(on); working = false }
  }
}

/// One thing, to read, change or forget.
struct MemoryDetail: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  var node: MemoryNode
  @State private var name = ""
  @State private var note = ""

  var body: some View {
    NavigationStack {
      Form {
        Section {
          // A sentence is named after itself, so there's one thing to change.
          if !node.isSentence { TextField("Name", text: $name).font(.body.weight(.semibold)) }
          TextField("What to remember", text: $note, axis: .vertical).lineLimit(1...12)
        } footer: {
          SwiftUI.Text("Tap to change it.")
        }
        if node.owner != nil || node.due != nil || node.kind == .todo {
          Section {
            if let o = node.owner { LabeledContent("Who", value: o == "me" ? "You" : o) }
            if let d = node.due { LabeledContent("When", value: d) }
            if node.kind == .todo { Button(node.done == nil ? "Mark done" : "Open it again") { model.setDone(node.id, node.done == nil) } }
          }
        }
        let ties = model.library.memory.linked(to: node.id)
        if !ties.isEmpty { Section("Connected to") { ForEach(ties, id: \.node.id) { l in LabeledContent(l.label, value: l.node.name) } } }
        Section { Button("Forget this", role: .destructive) { dismiss(); model.forget(node.id) } }
      }
      .scrollContentBackground(.hidden).background(Theme.background)
      .navigationTitle(MemoryMap.title(node.kind)).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Done") { model.edit(node.id, name: name, note: note); dismiss() } }
      }
      .onAppear { name = node.name; note = node.note }
    }
  }
}

/// Everything as text, to keep somewhere safe. Pasting it back in brings it all back.
struct MemoryCopy: Transferable {
  var text: String
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .plainText) { (copy: MemoryCopy) in Data(copy.text.utf8) }.suggestedFileName("Claude memory.txt")
  }
}
