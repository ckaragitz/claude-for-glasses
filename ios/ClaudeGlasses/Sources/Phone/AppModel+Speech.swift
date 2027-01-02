import ClaudeKit
import Foundation

// Claude talking: the start of an answer they asked for out loud, and news that can't wait for them to look.
extension AppModel {
  /// Claude has a voice, and it's on.
  var talks: Bool { voice != nil && settings.speech != .off }

  static let noVoice = "I don't have a voice yet. Add your ElevenLabs key in the app's Settings, under Claude's voice."

  /// `asked` when they want to hear it now, also with the voice off. `next` when it goes before what's still to be said.
  func speak(_ lines: [String], asked: Bool = false, next: Bool = false) {
    guard let voice, talks || asked, !quiet, !onCall, assisting == nil, !glasses.takingPhoto, micTest == nil, !deaf else { return }
    // Simulated glasses sound through whatever the iPhone uses.
    speaker.say(lines, as: settings.voiceId, with: voice, anywhere: settings.simulatedGlasses, next: next)
  }

  /// Quiet, now. What's left of the answer isn't said either.
  func hush() {
    answerVoice = nil
    speaker.stop()
  }

  /// What was asked out loud is answered out loud. Typing on the phone, or a button, isn't.
  func asSpoken(_ on: Bool, _ work: () -> Void) {
    let was = bySpeech
    bySpeech = on
    work()
    bySpeech = was
  }

  /// The answer that's coming in, as far as it can be said.
  func sayAnswer(done: Bool) {
    // The one line comes from what it says since its last step: "I'll look that up" isn't the answer.
    let text = answerVoice?.mode == .short ? chat.answer : chat.text
    guard let lines = answerVoice?.next(text, done: done) else { return }
    if done { answerVoice = nil }
    // With the voice off, there's only something to say when they asked to hear it.
    speak(lines, asked: true)
  }

  /// It goes and looks something up before it says more.
  func sayBeforeStep() {
    guard let lines = answerVoice?.goesOn(chat.text) else { return }
    speak(lines, asked: true)
  }

  /// All of something that's there already, or only its first line.
  func sayAll(_ text: String, _ mode: SpeechMode? = nil) {
    var a = SpokenAnswer(mode ?? settings.speech)
    speak(a.next(text, done: true), asked: mode != nil)
  }

  /// Says something they didn't just ask for. It waits for a sentence or an answer to end, and by then it may not matter any more.
  /// `soon` for what has its own time, like a timer: a long answer goes on after it.
  func announce(_ lines: [String], soon: Bool = false, while still: @escaping @MainActor () -> Bool) {
    guard talks else { return }
    if soon, speaker.speaking, micTest == nil { return speak(lines, next: true) }
    Task { @MainActor [weak self] in
      // A long answer or a long message can take minutes. After ten, it's old news.
      for _ in 0..<1200 {
        guard let self, still() else { return }
        if !self.speaker.speaking, ![.listening, .check].contains(self.screen), !self.chat.isBusy, self.micTest == nil { return self.speak(lines) }
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }

  /// "Photo Book", or a few words of what it's about.
  func spokenName(_ m: RunModel) -> String { splitTitle(m.title).project ?? titleFor(m.title) }

  /// "Claude, read it to me."
  func readAloud(_ said: String) {
    screen = before
    guard voice != nil else { return tell(said, Self.noVoice) }
    if let r = before.feedbackId.flatMap(report) {
      if let t = r.text { sayAll(([t.title + "."] + t.parts.dropLast().map(\.text)).joined(separator: " "), .everything) }
      return
    }
    // Still being written, so the rest is said as it comes.
    if before.runId == nil, chat.isBusy {
      answerVoice = SpokenAnswer(.everything)
      return sayAnswer(done: false)
    }
    let text = before.runId.map { id in runs.first { $0.id == id }?.feed.answer ?? "" } ?? (chat.text.isEmpty ? turns.first?.feed.text ?? "" : chat.text)
    guard !text.isEmpty else { return tell(said, "There's nothing to read yet.") }
    sayAll(text, .everything)
  }

  func switchVoice(_ said: String, _ on: Bool) {
    guard voice != nil else { return tell(said, Self.noVoice) }
    if !on { settings.speech = .off } else if settings.speech == .off { settings.speech = settings.speechWhenOn }
    tell(said, on ? "My voice is on. Say “voice off” when you want quiet." : "My voice is off. Say “voice on” to hear me again.")
  }

  // MARK: Setting it up

  /// Tries a key by saying something with it, and saves it if it's a real one. Returns what's wrong, if anything.
  func saveVoiceKey(_ key: String) async -> String? {
    let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !k.isEmpty else { return "Paste your key first." }
    let client = ElevenLabs(key: k)
    var problem: SpeechError?
    do { for try await _ in client.speak("Hi.", voice: settings.voiceId) { break } } catch { problem = error as? SpeechError }
    if let problem, problem.badKey { return problem.description }
    guard KeyStore.save(k, .elevenLabs) else { return "Couldn't save the key on this iPhone." }
    voice = client
    if settings.speech == .off { settings.speech = settings.speechWhenOn }
    return problem.map { "Saved. \($0)" }
  }

  func removeVoiceKey() {
    hush()
    KeyStore.delete(.elevenLabs)
    voice = nil
  }

  /// Plays through whatever is connected, so it can be tried without the glasses.
  func tryVoice(after wait: Double = 0) {
    guard let voice else { return }
    hush()
    finishing { [self] in
      try? await Task.sleep(for: .seconds(wait))
      let how = settings.speech == .everything ? "I'll read you whole answers, and code stays on your display." : "I'll keep it short, and the rest will be on your display."
      speaker.say(["Hello. This is how I sound.", how], as: settings.voiceId, with: voice, anywhere: true)
    }
  }
}
