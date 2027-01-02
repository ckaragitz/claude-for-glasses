import AVFAudio
import ClaudeKit
import SwiftUI

/// Tries the two ways to get the sound of the glasses' microphones, and shows what came of it.
struct MicTestView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
  @State private var player: AVAudioPlayer?
  @State private var copied = false
  @State private var deleting = false

  var body: some View {
    Form {
      Section {
        if let t = model.micTest {
          VStack(alignment: .leading, spacing: 6) {
            SwiftUI.Text(t.title).font(Theme.title(22))
            SwiftUI.Text(t.detail).foregroundStyle(Theme.secondary)
            if t.stage == .say, let other = t.round.other { SwiftUI.Text("The other person: “\(other)”").foregroundStyle(Theme.ice) }
          }
          Button("Stop", role: .destructive) { model.stopMicTest() }
        } else if model.assisting != nil {
          Label("Assistant is listening. Try this once it's finished", systemImage: "waveform").foregroundStyle(Theme.secondary)
        } else if model.deaf {
          Label(model.glassesStatus == .closed ? "Open Claude on your glasses first" : "Put your glasses on first", systemImage: "eyeglasses").foregroundStyle(Theme.secondary)
        } else if model.micTask != nil {
          // A stopped round is still on its way out, or iOS is asking for the microphone. Nothing can be started meanwhile.
          Label("One moment…", systemImage: "mic").foregroundStyle(Theme.secondary)
        } else {
          Label(ready, systemImage: "mic")
        }
        if let p = model.micProblem { SwiftUI.Text(p).font(.footnote).foregroundStyle(.orange) }
      } footer: {
        SwiftUI.Text("A faster Talk needs the sound of your voice, and your glasses have two ways to give it. This finds out which one works. Each round takes about half a minute: read the sentence on your glasses out loud, then listen to Claude. “Claude, …” doesn't work meanwhile.")
      }

      ForEach(MicTest.Way.allCases, id: \.self) { way in
        Section {
          ForEach(MicTest.Round.allCases, id: \.self) { row(way, $0) }
        } header: {
          SwiftUI.Text(way.name)
        } footer: {
          SwiftUI.Text(way == .call ? "Made for phone calls, and aimed at you." : "Comes with the camera's video, so the camera is on meanwhile. The pictures are thrown away.")
        }
      }

      if !model.micResults.isEmpty {
        Section {
          Button { UIPasteboard.general.string = MicTest.report(model.micResults); copied = true } label: { Label(copied ? "Copied" : "Copy the results", systemImage: copied ? "checkmark" : "doc.on.doc") }
          Button(role: .destructive) { deleting = true } label: { Label("Delete results and recordings", systemImage: "trash").foregroundStyle(.red) }
            .confirmationDialog("Delete all of it?", isPresented: $deleting, titleVisibility: .visible) {
              Button("Delete", role: .destructive) { player = nil; model.eraseMicTest() }
            }
        } footer: {
          SwiftUI.Text("The recordings stay on this iPhone. What you copy has the numbers, and none of the words.")
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Microphone test").navigationBarTitleDisplayMode(.inline)
    .onChange(of: phase, initial: true) { _, now in
      guard now == .active else { return }
      model.loadMicResults()
      Task { await model.writeMicTexts() }
    }
    .onChange(of: model.micResults) { copied = false }
    .onDisappear { model.stopMicTest(); player = nil }
  }

  private var ready: String {
    let left = MicTest.Way.allCases.flatMap { w in MicTest.Round.allCases.filter { MicTest.newest(model.micResults, w, $0) == nil } }.count
    return left == 0 ? "All done. Copy the results below" : left == 6 ? "Ready. Start with the first one" : "\(left) left"
  }

  @ViewBuilder private func row(_ way: MicTest.Way, _ round: MicTest.Round) -> some View {
    let r = MicTest.newest(model.micResults, way, round)
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        SwiftUI.Text(round.name).font(.body.weight(.semibold))
        Spacer()
        Button(r == nil ? "Start" : "Again") { player = nil; model.startMicTest(way, round) }
          .buttonStyle(.bordered).disabled(model.micTask != nil || model.deaf || model.onCall || model.assisting != nil)
          .accessibilityLabel("\(r == nil ? "Start" : "Again"), \(way.name), \(round.name)")
      }
      if r == nil {
        SwiftUI.Text("You say: “\(round.say)”").font(.footnote).foregroundStyle(Theme.secondary)
        if let other = round.other { SwiftUI.Text("At the same time, someone next to you says: “\(other)”").font(.footnote).foregroundStyle(Theme.secondary) }
        if round == .locked { SwiftUI.Text("Lock your iPhone when it asks you to. Take a short breath at the dots.").font(.footnote).foregroundStyle(Theme.secondary) }
      }
      if let r {
        ForEach(r.lines, id: \.self) { SwiftUI.Text($0).font(.footnote) }
        if let d = r.device { SwiftUI.Text("Recorded through “\(d)”. If that isn't your glasses, turn it off and do this one again.").font(.footnote).foregroundStyle(Theme.secondary) }
        if let text = r.text, !text.isEmpty { SwiftUI.Text("It heard: “\(text)”").font(.footnote).foregroundStyle(Theme.secondary) }
        Picker("Was the sentence on your glasses the whole time?", selection: Binding(get: { r.sawScreen }, set: { model.judge(r.id, sawScreen: $0) })) {
          SwiftUI.Text("Choose").tag(Bool?.none)
          SwiftUI.Text("Yes").tag(Bool?.some(true))
          SwiftUI.Text("No").tag(Bool?.some(false))
        }
        .font(.footnote)
        if r.spoke {
          Picker("How did Claude sound?", selection: Binding(get: { r.voice }, set: { model.judge(r.id, voice: $0) })) {
            SwiftUI.Text("Choose").tag(MicTest.Voice?.none)
            ForEach(MicTest.Voice.allCases, id: \.self) { SwiftUI.Text($0.name).tag(MicTest.Voice?.some($0)) }
          }
          .font(.footnote)
        }
        if let file = model.recording(of: r) {
          Button { play(file) } label: { Label("Play the recording", systemImage: "play.fill").font(.footnote) }.buttonStyle(.borderless)
        }
      }
    }
    .padding(.vertical, 2)
  }

  private func play(_ file: URL) {
    // Not while a stopped round is still on its way out either.
    guard model.micTask == nil else { return }
    try? Sound.forPlaying()
    player = try? AVAudioPlayer(contentsOf: file)
    player?.play()
  }
}
