import AVFAudio
import ClaudeKit
import Foundation
import Speech

// The microphone test in Settings: two ways to hear the wearer, tried on their own glasses. What it finds decides which one a faster Talk uses.
extension AppModel {
  // MARK: One round

  /// Gets the microphone, has them say a sentence, and lets Claude talk while it's still on.
  func startMicTest(_ way: MicTest.Way, _ round: MicTest.Round) {
    guard micTask == nil, !deaf, !onCall, assisting == nil else { return }
    guard !glasses.takingPhoto else { micProblem = "Wait until your glasses are done with the photo."; return }
    micProblem = nil
    micTask = Task { @MainActor in
      if let no = await micRefused(way) { micProblem = no } else if !Task.isCancelled { await runMicTest(way, round) }
      // Stopped while the glasses were still changing over: both had to wait for that.
      if Task.isCancelled { updateMicrophone(); updateAwake() }
      // The glasses need a moment to close one before the next can open. Not in this task, because a stopped one doesn't wait.
      if Task.isCancelled { await Task { try? await Task.sleep(for: .seconds(2)) }.value }
      micTask = nil
      await writeMicTexts()
    }
  }

  /// They had enough, or something else needs the microphone. Nothing of this round is kept.
  func stopMicTest() {
    micTask?.cancel()
    // Claude may be in the middle of its sentence.
    if micTest != nil { hush() }
    endMicTest()
  }

  private func endMicTest() {
    micOpen?.close()
    micOpen = nil
    let was = micTest != nil
    micTest = nil
    if screen == .micTest { show(.home, byItself: true) }
    guard was else { return }
    updateMicrophone()
    updateAwake()
  }

  /// Asks for what it needs, and says what to do when that's refused.
  private func micRefused(_ way: MicTest.Way) async -> String? {
    switch way {
    case .call: guard await CallMicrophone.allowed() else { return "Allow the microphone for Claude in the iPhone's Settings, under Apps." }
    case .camera: if !settings.simulatedGlasses { guard await glasses.requestCameraPermission() else { return "Allow the camera for Claude in the Meta AI app, then try again." } }
    }
    // Without this one there's no text, and everything else still works.
    _ = await OnThisPhone.allowed()
    return nil
  }

  private func runMicTest(_ way: MicTest.Way, _ round: MicTest.Round) async {
    hush()
    micTest = MicTest.Going(way: way, round: round)
    show(.micTest)
    updateMicrophone()
    updateAwake()
    var result = MicTest.Result(way: way, round: round)
    result.simulated = settings.simulatedGlasses
    let log = SoundLog()
    var take = SoundTake()
    do {
      if round == .locked { try await Task.sleep(for: .seconds(MicTest.toLock)) }
      micTest?.stage = .opening
      // On its own, because the screen is most likely to go while the glasses change over, and that's waited for.
      micScreen = ScreenWatch()
      let watching = Task { @MainActor [weak self] in
        while let self, !Task.isCancelled {
          self.micScreen.look(self.glasses.isDisplayReady, at: self.now)
          try? await Task.sleep(for: .milliseconds(50))
        }
      }
      defer { watching.cancel() }
      await glasses.speechOff()
      try Task.checkCancellation()
      result.wasLocked = !inFront
      let asked = now
      do {
        let mic = try await openMic(way, into: log)
        result.device = mic.device
        try await wait(MicTest.patience) {
          log.hears(mic.isOn)
          return log.firstAt != nil
        }
        if let first = log.firstAt {
          result.firstSound = max(0, first - asked)
          micTest?.stage = .say
          try await wait(MicTest.window)
          // Before Claude talks, or the recording would have that in it.
          take = log.end()
          result.rate = take.rate
          result.seconds = take.seconds
          result.missing = take.missing
          result.spoke = try await letClaudeTalk()
        }
        if result.firstSound == nil || mic.problem != nil { result.problem = mic.problem }
      } catch {
        try Task.checkCancellation()
        result.problem = CallMicrophone.words(for: error)
      }
      micOpen?.close()
      micOpen = nil
      micTest?.stage = .closing
      try await wait(2)
      // It may come back by itself, which also says something.
      if !micScreen.isOn { try await wait(20) { self.micScreen.isOn } }
      result.screenGone = micScreen.gone(at: now)
      result.screenBack = micScreen.isOn
      glasses.log.notice("Microphone test: \(way.rawValue, privacy: .public), \(round.rawValue, privacy: .public). First sound: \(result.firstSound ?? -1, format: .fixed(precision: 2)) s, \(result.rate ?? 0) Hz, missing: \(result.missing, format: .fixed(precision: 1)) s, screen gone: \(result.screenGone ?? 0, format: .fixed(precision: 1)) s, locked: \(result.wasLocked), problem: \(result.problem != nil)")
      try Task.checkCancellation()
      keep(result, take)
    } catch {}
    // When they stopped it, that's done already.
    if !Task.isCancelled { endMicTest() }
  }

  private func openMic(_ way: MicTest.Way, into log: SoundLog) async throws -> any GlassesSound {
    switch way {
    case .call:
      let mic = CallMicrophone(into: log, anywhere: settings.simulatedGlasses)
      micOpen = mic
      try await mic.open()
      return mic
    case .camera:
      let mic = try glasses.cameraSound(into: log)
      micOpen = mic
      return mic
    }
  }

  /// How Claude's voice sounds while the microphone is on. False when nothing was heard of it.
  private func letClaudeTalk() async throws -> Bool {
    guard let voice else { return false }
    let before = speaker.audible
    micTest?.stage = .voice
    speaker.say(["This is how I sound while the microphone is on. On Saturday it'll be sunny in Lisbon, with a little wind in the afternoon."],
                as: settings.voiceId, with: voice, anywhere: settings.simulatedGlasses)
    try await wait(20) { !self.speaker.speaking }
    if speaker.speaking { hush() }
    return speaker.audible != before
  }

  /// Until it's `over`, or for this long.
  private func wait(_ seconds: TimeInterval, until over: () -> Bool = { false }) async throws {
    let end = now + seconds
    while !over(), now < end { try await Task.sleep(for: .milliseconds(50)) }
  }

  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  // MARK: What it found

  /// What they said about it themselves.
  func judge(_ id: String, sawScreen: Bool? = nil, voice: MicTest.Voice? = nil) {
    guard let i = micResults.firstIndex(where: { $0.id == id }) else { return }
    if let sawScreen { micResults[i].sawScreen = sawScreen }
    if let voice { micResults[i].voice = voice }
    saveMicResults()
  }

  func loadMicResults() {
    guard micResults.isEmpty, let file = Self.micFile("results.json"), let data = try? Data(contentsOf: file) else { return }
    micResults = (try? JSONDecoder().decode([MicTest.Result].self, from: data)) ?? []
  }

  func recording(of r: MicTest.Result) -> URL? {
    Self.micFile("\(r.id).wav").flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
  }

  func eraseMicTest() {
    stopMicTest()
    micResults = []
    if let dir = Self.micFolder { try? FileManager.default.removeItem(at: dir) }
  }

  private func keep(_ r: MicTest.Result, _ take: SoundTake) {
    loadMicResults()
    if let why = MicTest.keeps(MicTest.newest(micResults, r.way, r.round), over: r) { micProblem = why; return }
    // A round that's done again replaces the old one.
    for old in micResults where old.way == r.way && old.round == r.round { recording(of: old).map { try? FileManager.default.removeItem(at: $0) } }
    micResults.removeAll { $0.way == r.way && $0.round == r.round }
    micResults.append(r)
    if !take.samples.isEmpty { Self.write(take.wav, "\(r.id).wav") }
    saveMicResults()
  }

  private func saveMicResults() { if let data = try? JSONEncoder().encode(micResults) { Self.write(data, "results.json") } }

  /// The iPhone writes down what's in the recordings. It may not do that while it's locked, so this also runs when they come back to the page.
  func writeMicTexts() async {
    guard micTest == nil else { return }
    guard !micWriting else { micWriteAgain = true; return }
    micWriting = true
    defer { micWriting = false }
    // Looked up each time, because another round may be done by then. That one is heard first, so this stops while it's going on.
    var tried: Set<String> = []
    while micTest == nil {
      // They unlocked it meanwhile, so what didn't work before may work now.
      if micWriteAgain { micWriteAgain = false; tried = [] }
      guard let r = micResults.first(where: { $0.text == nil && !tried.contains($0.id) }) else { break }
      tried.insert(r.id)
      guard let file = recording(of: r), let text = await OnThisPhone.words(in: file), let i = micResults.firstIndex(where: { $0.id == r.id }) else { continue }
      micResults[i].text = text
      saveMicResults()
    }
  }

  private static var micFolder: URL? {
    try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("MicTest", isDirectory: true)
  }
  private static func micFile(_ name: String) -> URL? { micFolder?.appendingPathComponent(name) }

  /// Encrypted, and never in a backup.
  private static func write(_ data: Data, _ name: String) {
    guard var dir = micFolder else { return }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var v = URLResourceValues()
    v.isExcludedFromBackup = true
    try? dir.setResourceValues(v)
    try? data.write(to: dir.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}

/// Speech to text that never leaves the iPhone.
enum OnThisPhone {
  nonisolated static func allowed() async -> Bool {
    await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
  }

  /// Nil when it can't be done now. Empty when nobody said anything.
  nonisolated static func words(in file: URL) async -> String? {
    guard SFSpeechRecognizer.authorizationStatus() == .authorized, let writer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
          writer.isAvailable, writer.supportsOnDeviceRecognition else { return nil }
    let request = SFSpeechURLRecognitionRequest(url: file)
    request.requiresOnDeviceRecognition = true
    let pieces = Pieces()
    // It stops when nobody holds on to it.
    defer { withExtendedLifetime(writer) {} }
    return try? await withCheckedThrowingContinuation { (c: CheckedContinuation<String?, Error>) in
      let once = OnceBox(c)
      writer.recognitionTask(with: request) { result, error in
        if let result {
          let all = pieces.add(result.bestTranscription.formattedString)
          if result.isFinal { once.resume(.success(all)) }
        } else if let error {
          // Its own number for "no speech", which can also be about the rest. After anything else it's tried again later.
          once.resume(.success((error as NSError).code == 1110 ? pieces.all : nil))
        }
      }
      Task {
        try? await Task.sleep(for: .seconds(30))
        once.resume(.success(nil))
      }
    }
  }

  /// The results come in on a thread of their own.
  private final class Pieces: @unchecked Sendable {
    private let lock = NSLock()
    private var written = WrittenPieces()
    func add(_ text: String) -> String { lock.withLock { written.add(text); return written.all } }
    var all: String { lock.withLock { written.all } }
  }
}
