import Foundation

/// Trying out the glasses' microphones. Their own speech recognition only gives words. To know sooner when someone has finished, and who is talking,
/// Talk would need the sound itself. There are two ways to get that, and only real glasses can say what each one costs.
public enum MicTest {
  public enum Way: String, Codable, Sendable, CaseIterable {
    /// The one for phone calls. It's aimed at the wearer, and Claude's voice sounds like a call while it's on.
    case call
    /// The sound that comes with the camera's video. It hears everyone, and the camera is on.
    case camera

    public var name: String { self == .call ? "Call microphone" : "Camera sound" }
  }

  /// What's different each time.
  public enum Round: String, Codable, Sendable, CaseIterable {
    case quiet, people, locked

    public var name: String {
      switch self {
      case .quiet: "In a quiet room"
      case .people: "With someone talking"
      case .locked: "With the iPhone locked"
      }
    }

    /// What the wearer says. The same for both ways, so they can be compared. The last one has a pause in the middle, to find out later
    /// what can tell a pause from the end.
    public var say: String {
      switch self {
      case .quiet: "How is the weather in Lisbon on Saturday?"
      case .people: "Which trains go from Lisbon to Porto tomorrow morning?"
      case .locked: "How long does it take to walk … from the castle to the river?"
      }
    }

    /// What someone next to them says meanwhile.
    public var other: String? { self == .people ? "Mike, did you call Steve about dinner yet?" : nil }
  }

  /// What the wearer thought of Claude's voice while the microphone was on.
  public enum Voice: String, Codable, Sendable, CaseIterable {
    case good, fine, bad
    public var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
  }

  /// Where a round is, and what's on the glasses and the iPhone meanwhile.
  public enum Stage: Sendable, Equatable { case lock, opening, say, voice, closing }

  public struct Going: Sendable, Equatable {
    public var way: Way
    public var round: Round
    public var stage: Stage

    public init(way: Way, round: Round) {
      self.way = way
      self.round = round
      stage = round == .locked ? .lock : .opening
    }

    public var title: String {
      switch stage {
      case .lock: "Lock your iPhone now"
      case .opening: "Wait for it…"
      case .say: "Say this now"
      case .voice: "Now listen to me"
      case .closing: "Almost done"
      }
    }

    public var detail: String {
      switch stage {
      case .lock: "It starts by itself. Keep looking at your glasses."
      case .opening: "The \(way == .call ? "microphone" : "camera") is starting. Then you say: “\(round.say)”"
      case .say: "“\(round.say)”"
      case .voice: "Is this clear enough for an answer?"
      case .closing: "Seeing if your screen stays on."
      }
    }
  }

  /// How long they have for locking the iPhone.
  public static let toLock: TimeInterval = 8
  /// How long they have to say it, once the microphone hears something.
  public static let window: TimeInterval = 9
  /// The camera takes a while to start. After this nothing is coming.
  public static let patience: TimeInterval = 15

  /// One round of one way.
  public struct Result: Codable, Sendable, Equatable, Identifiable {
    /// Its recording has this name too.
    public var id: String
    public var at: Date
    public var way: Way
    public var round: Round
    /// From asking for the microphone to the first sound from the glasses. Nil when none came.
    public var firstSound: Double?
    public var rate: Double?
    public var seconds: Double = 0
    /// Sound that never arrived.
    public var missing: Double = 0
    /// How long the glasses' screen was gone. Nil when it never was.
    public var screenGone: Double?
    public var screenBack = true
    /// Made with simulated glasses, so it's the iPhone's own microphone.
    public var simulated = false
    /// What the iPhone calls the headset it recorded. Earbuds or a car can be one too. Only for the wearer, because it can have a name in it.
    public var device: String?
    /// The app was behind the lock screen when it asked for the microphone.
    public var wasLocked = false
    public var spoke = false
    public var problem: String?
    /// What the iPhone made of the recording, on its own.
    public var text: String?
    /// The wearer's own word: the sentence stayed on their glasses.
    public var sawScreen: Bool?
    public var voice: Voice?

    public init(id: String = UUID().uuidString, at: Date = Date(), way: Way, round: Round) {
      self.id = id
      self.at = at
      self.way = way
      self.round = round
    }

    /// What there is to know about it, a line each. No words that were said, so it can be sent to someone.
    public var lines: [String] {
      var l: [String] = simulated ? ["Not from real glasses"] : []
      if let problem { l.append(problem) }
      if let firstSound {
        l.append("First sound after \(Self.short(firstSound)) s" + (rate.map { ", \(Self.short($0 / 1000)) kHz" } ?? ""))
        if missing >= 0.3 { l.append("\(Self.short(missing)) of \(Self.short(seconds + missing)) s didn't arrive") }
      } else if problem == nil { l.append("No sound came") }
      if let text, firstSound != nil {
        let mine = MicTest.heard(round.say, in: text)
        l.append("\(mine.heard) of \(mine.of) words right" + (round.other.map { o in
          let other = MicTest.heard(o, in: text)
          return ", and \(other.heard) of \(other.of) from the other person"
        } ?? ""))
      }
      l.append(screenGone.map { "Screen gone for \(Self.short($0)) s" + (screenBack ? "" : ", and it didn't come back") } ?? (sawScreen == false ? "Screen on, but nothing to see on it" : "Screen stayed on"))
      if round == .locked, !wasLocked { l.append("The iPhone wasn't locked") }
      if let voice { l.append("Claude's voice: \(voice.rawValue)") }
      return l
    }

    private static func short(_ n: Double) -> String {
      let tenths = (n * 10).rounded() / 10
      return tenths == tenths.rounded() ? String(Int(tenths)) : String(tenths)
    }
  }

  /// All of it, to send to whoever builds this. Only the newest try of each round counts.
  public static func report(_ results: [Result]) -> String {
    Way.allCases.compactMap { way in
      let rounds = Round.allCases.compactMap { r in newest(results, way, r).map { "- \(r.name): \($0.lines.joined(separator: ". "))" } }
      return rounds.isEmpty ? nil : ([way.name] + rounds).joined(separator: "\n")
    }.joined(separator: "\n\n")
  }

  /// Why a new try doesn't replace the one before. Nil when it does.
  public static func keeps(_ old: Result?, over new: Result) -> String? {
    guard let old, !old.simulated else { return nil }
    if new.simulated { return "That worked, but it isn't kept. There's a result from your real glasses." }
    if old.firstSound != nil, new.firstSound == nil { return "That one didn't work, so the result from before stays. \(new.problem ?? "No sound came")." }
    return nil
  }

  /// Which headset is the glasses, by its name. Otherwise it's the one that sound goes to, and if that isn't one either, the first.
  public static func glasses(among headsets: [String], playing: String?) -> Int? {
    headsets.firstIndex { h in ["ray-ban", "rayban", "meta", "oakley"].contains { h.lowercased().contains($0) } } ?? headsets.firstIndex { $0 == playing } ?? headsets.indices.first
  }

  public static func newest(_ results: [Result], _ way: Way, _ round: Round) -> Result? {
    results.filter { $0.way == way && $0.round == round }.max { $0.at < $1.at }
  }

  /// How many words of a sentence are in a text, in the same order.
  public static func heard(_ sentence: String, in text: String) -> (heard: Int, of: Int) {
    let a = words(sentence), b = words(text)
    var best = Array(repeating: 0, count: b.count + 1)
    for w in a {
      var before = 0
      for (i, v) in b.enumerated() {
        let here = best[i + 1]
        best[i + 1] = w == v ? before + 1 : max(here, best[i])
        before = here
      }
    }
    return (best.last ?? 0, a.count)
  }

  static func words(_ s: String) -> [String] {
    s.lowercased().filter { !"'’".contains($0) }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }
}

/// The text of a recording, as the iPhone writes it. After a pause it can start over, and then only has the last part. This keeps what came before.
public struct WrittenPieces: Sendable {
  private var before = ""
  private var now = ""
  public init() {}

  public mutating func add(_ text: String) {
    if MicTest.words(now).count - MicTest.words(text).count >= 3 { before = all }
    now = text
    // All of it came after all.
    let had = MicTest.heard(before, in: text)
    if had.heard == had.of { before = "" }
  }

  public var all: String { [before, now].filter { !$0.isEmpty }.joined(separator: " ") }
}

/// The sound of one round, as it comes in. It counts from the first sound that isn't pure silence: until the microphone is really on, that's all there is.
public struct SoundTake: Sendable {
  public private(set) var samples: [Float] = []
  /// How many a second. What comes in later at another speed is fitted to this one.
  public private(set) var rate: Double?
  public private(set) var firstAt: TimeInterval?
  private var lastAt: TimeInterval = 0
  /// Nobody needs more than this, and it's kept in memory.
  static let most: TimeInterval = 30

  public init() {}

  public var seconds: Double { rate.map { Double(samples.count) / $0 } ?? 0 }
  /// What should have come by now, but didn't. A little is only timing.
  public var missing: Double { firstAt.map { max(0, lastAt - $0 - seconds) } ?? 0 }

  /// `now` is when this piece was complete.
  public mutating func add(_ more: [Float], rate new: Double, at now: TimeInterval) {
    guard new > 0, !more.isEmpty, seconds < Self.most, firstAt != nil || more.contains(where: { abs($0) > 1 / 65536 }) else { return }
    if firstAt == nil {
      firstAt = now - Double(more.count) / new
      rate = new
    }
    lastAt = now
    samples += Self.fit(more, from: new, to: rate ?? new)
  }

  /// It's over now, so what hasn't come by now is missing too.
  public mutating func end(at now: TimeInterval) { lastAt = max(lastAt, now) }

  static func fit(_ s: [Float], from: Double, to: Double) -> [Float] {
    guard from != to, s.count > 1 else { return s }
    return (0..<Int((Double(s.count) * to / from).rounded())).map { i in
      let x = min(Double(i) * from / to, Double(s.count - 1)), n = Int(x), part = Float(x - Double(n))
      return n + 1 < s.count ? s[n] * (1 - part) + s[n + 1] * part : s[n]
    }
  }

  /// A sound file: one channel, 16 bits.
  public var wav: Data {
    let speed = UInt32(rate ?? 16_000), bytes = UInt32(samples.count * 2)
    var d = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func put(_ name: String) { d.append(contentsOf: name.utf8) }
    put("RIFF"); put(36 + bytes); put("WAVEfmt "); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(speed); put(speed * 2); put(UInt16(2)); put(UInt16(16))
    put("data"); put(bytes)
    for s in samples { put(Int16((max(-1, min(1, s)) * 32767).rounded())) }
    return d
  }
}

/// Takes the sound in on whatever thread it comes.
public final class SoundLog: @unchecked Sendable {
  private let lock = NSLock()
  private var take = SoundTake()
  private var open = false
  private var over = false

  public init() {}

  /// Whether it's the glasses that are heard. Until they've changed over, and when they drop out, it's the iPhone's own microphone, and nothing of that
  /// goes in.
  public func hears(_ glasses: Bool) { lock.withLock { open = glasses && !over } }
  /// Nothing more goes in.
  public func end(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> SoundTake {
    lock.withLock {
      if !over { take.end(at: now) }
      open = false
      over = true
      return take
    }
  }
  public var firstAt: TimeInterval? { lock.withLock { take.firstAt } }

  public func add(_ samples: [Float], rate: Double, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    lock.withLock { if open { take.add(samples, rate: rate, at: now) } }
  }
}

/// Whether the glasses' screen stayed, from a look every moment.
public struct ScreenWatch: Sendable {
  private var goneSince: TimeInterval?
  private var total = 0.0
  private var went = false
  public init() {}

  public mutating func look(_ on: Bool, at now: TimeInterval) {
    if on, let since = goneSince { total += now - since; goneSince = nil }
    if !on, goneSince == nil { goneSince = now; went = true }
  }

  public var isOn: Bool { goneSince == nil }
  /// How long it was gone altogether. Nil when it never was.
  public func gone(at now: TimeInterval) -> Double? { went ? total + (goneSince.map { now - $0 } ?? 0) : nil }
}
