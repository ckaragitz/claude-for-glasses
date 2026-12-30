import ClaudeKit
import SwiftUI

/// Shows what the glasses make of "Claude", and lets the wearer say which word that was.
struct NameView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase

  var body: some View {
    let tries = model.nameTries ?? [], names = model.settings.learnedNames
    Form {
      Section {
        if model.assisting != nil {
          Label("Assistant is listening. Try this once it's finished", systemImage: "waveform").foregroundStyle(Theme.secondary)
        } else if model.glassesStatus != .connected {
          Label(model.glassesStatus == .closed ? "Open Claude on your glasses first" : "Put your glasses on first", systemImage: "eyeglasses").foregroundStyle(Theme.secondary)
        } else {
          Label(tries.isEmpty ? "Say “Claude”" : "Say it again", systemImage: "waveform")
        }
        ForEach(tries) { row($0) }
      } header: {
        SwiftUI.Text("What the glasses hear")
      } footer: {
        SwiftUI.Text("Say “Claude” a few times, with a pause after each. The glasses write down what they hear, and for some voices that's another word. If one shows up, tap it, and it counts as “Claude” from then on. Then try it with a question: “Claude, what time is it?” Only that goes to Claude, as always. The rest stays on this iPhone, and it's gone when you leave this screen.")
      }

      if !names.isEmpty {
        Section {
          ForEach(names, id: \.self) { SwiftUI.Text("“\($0)”") }
            .onDelete { model.settings.learnedNames.remove(atOffsets: $0) }
        } header: {
          SwiftUI.Text("Also counts as “Claude”")
        } footer: {
          SwiftUI.Text("Only at the start, before a pause or a request. Swipe to remove one.")
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Your “Claude”").navigationBarTitleDisplayMode(.inline)
    .onChange(of: phase, initial: true) { _, now in if now == .active { model.startNaming() } }
    .onDisappear { model.stopNaming() }
  }

  @ViewBuilder private func row(_ t: AppModel.NameAttempt) -> some View {
    switch VoiceRouter.tried(t.heard, learned: model.settings.learnedNames) {
    case .works:
      LabeledContent { Label("Works", systemImage: "checkmark").foregroundStyle(Theme.green) } label: { SwiftUI.Text("“\(t.heard)”") }
    case .new(let name):
      Button { model.learnName(name) } label: {
        LabeledContent { SwiftUI.Text("“\(name)” was “Claude”").foregroundStyle(Theme.accent) } label: { SwiftUI.Text("“\(t.heard)”").foregroundStyle(.white) }
      }
    case .common(let name):
      LabeledContent { SwiftUI.Text("“\(name)” is too common").foregroundStyle(Theme.secondary) } label: { SwiftUI.Text("“\(t.heard)”") }
    case nil:
      SwiftUI.Text("“\(t.heard)”")
    }
  }
}
