import ClaudeKit
import SwiftUI

/// Claude's own voice: the ElevenLabs key, which voice, and how much it says.
struct ClaudeVoiceView: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""
  @State private var checking = false
  @State private var problem: String?
  @State private var confirming = false
  @State private var other = ""

  var body: some View {
    Form {
      if model.voice == nil { keySection } else {
        howMuch
        voices
        tryIt
        Section {
          Button("Remove ElevenLabs key", role: .destructive) { confirming = true }
            .confirmationDialog("Remove the key from this iPhone?", isPresented: $confirming, titleVisibility: .visible) {
              Button("Remove key", role: .destructive) { model.removeVoiceKey(); problem = nil }
            } message: { SwiftUI.Text("Claude stops talking. Answers are still on the display.") }
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Claude's voice").navigationBarTitleDisplayMode(.inline)
    .onAppear { if !SpeakingVoice.british.contains(where: { $0.id == model.settings.voiceId }) { other = model.settings.voiceId } }
  }

  private var keySection: some View {
    Section {
      SecureField("ElevenLabs API key", text: $draft).textInputAutocapitalization(.never).autocorrectionDisabled()
      KeyHelp(key: $draft, from: "https://elevenlabs.io/app/settings/api-keys")
      Button(checking ? "Checking…" : "Save key") {
        checking = true
        Task {
          problem = await model.saveVoiceKey(draft)
          checking = false
          if model.voice != nil { draft = "" }
        }
      }
      .disabled(draft.isEmpty || checking)
      if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
    } footer: {
      SwiftUI.Text("Claude talks to you through the glasses, with a British voice from ElevenLabs. These voices need a paid ElevenLabs plan. When you create the key, let it do only Text to Speech, and give it a credit limit. It stays in this iPhone's Keychain and is only sent to ElevenLabs.")
    }
  }

  private var howMuch: some View {
    @Bindable var model = model
    return Section {
      Picker("Claude says", selection: $model.settings.speech) {
        SwiftUI.Text("Nothing").tag(SpeechMode.off)
        SwiftUI.Text("One short line").tag(SpeechMode.short)
        SwiftUI.Text("Whole answers").tag(SpeechMode.everything)
      }
      if let problem = problem ?? model.speaker.problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
    } footer: {
      SwiftUI.Text("Claude answers out loud when you ask out loud, and tells you when a job is done or needs you, and about reminders and heads-ups. Never code or commands, and never through this iPhone's speaker. Say “Claude, stop” or press the action button for quiet, or “Claude, read it to me” to hear all of an answer.")
    }
  }

  private var voices: some View {
    Section {
      ForEach(SpeakingVoice.british) { v in
        Button { pick(v.id) } label: {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              SwiftUI.Text(v.name).foregroundStyle(Color.primary)
              SwiftUI.Text(v.about).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if model.settings.voiceId == v.id { SwiftUI.Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
          }
          .contentShape(Rectangle())
        }
        .accessibilityAddTraits(model.settings.voiceId == v.id ? .isSelected : [])
      }
      TextField("Another voice's ID", text: $other).textInputAutocapitalization(.never).autocorrectionDisabled()
        .onSubmit {
          let id = other.filter { $0.isLetter || $0.isNumber }
          if !id.isEmpty { pick(id) }
        }
    } header: {
      SwiftUI.Text("Voice")
    } footer: {
      SwiftUI.Text("Tap one to hear it. For any other voice in your ElevenLabs account, paste its voice ID.")
    }
  }

  private var tryIt: some View {
    Section {
      Button { model.tryVoice() } label: { Label("Hear it now", systemImage: "speaker.wave.2") }
      Button { model.tryVoice(after: 10) } label: { Label("Hear it in 10 seconds", systemImage: "lock") }
      if let l = model.speaker.last { LabeledContent("Last time", value: String(format: "%.1f s, through ", l.seconds) + l.output) }
    } header: {
      SwiftUI.Text("Try it")
    } footer: {
      SwiftUI.Text("With your glasses on, lock the iPhone in those 10 seconds to check that Claude still talks. The time is from asking for the sound to hearing it.")
    }
  }

  private func pick(_ id: String) {
    problem = nil
    model.settings.voiceId = id
    if SpeakingVoice.british.contains(where: { $0.id == id }) { other = "" }
    model.tryVoice()
  }
}
