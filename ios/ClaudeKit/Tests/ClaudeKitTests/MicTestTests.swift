import XCTest

@testable import ClaudeKit

final class MicTestTests: XCTestCase {
  // MARK: The sound

  private func tone(_ seconds: Double, _ rate: Double) -> [Float] { (0..<Int(seconds * rate)).map { Float(sin(Double($0) / rate * 440 * 2 * .pi)) * 0.5 } }

  func testTheFirstSoundIsNotTheSilenceBeforeTheMicrophoneIsOn() {
    var t = SoundTake()
    for i in 1...10 { t.add([Float](repeating: 0, count: 1600), rate: 16_000, at: Double(i) * 0.1) }
    XCTAssertNil(t.firstAt)
    XCTAssertEqual(t.seconds, 0)
    t.add(tone(0.1, 16_000), rate: 16_000, at: 1.1)
    XCTAssertEqual(t.firstAt!, 1.0, accuracy: 0.001)
    // Once it's on, a quiet moment is part of the recording.
    t.add([Float](repeating: 0, count: 1600), rate: 16_000, at: 1.2)
    XCTAssertEqual(t.seconds, 0.2, accuracy: 0.001)
    XCTAssertEqual(t.missing, 0, accuracy: 0.001)
  }

  func testSoundThatDidNotArriveIsCounted() {
    var t = SoundTake()
    t.add(tone(0.1, 16_000), rate: 16_000, at: 1)
    t.add(tone(0.1, 16_000), rate: 16_000, at: 2)
    XCTAssertEqual(t.missing, 0.9, accuracy: 0.001)
  }

  func testACallMicrophoneThatGetsBetterHalfwayKeepsItsSpeed() {
    var t = SoundTake()
    t.add(tone(0.5, 8_000), rate: 8_000, at: 0.5)
    t.add(tone(0.5, 16_000), rate: 16_000, at: 1)
    XCTAssertEqual(t.rate, 8_000)
    XCTAssertEqual(t.samples.count, 8_000)
    XCTAssertEqual(t.missing, 0, accuracy: 0.001)
    // It's still the same tone.
    for (a, b) in zip(t.samples.dropFirst(4_000), tone(0.5, 8_000)) { XCTAssertEqual(a, b, accuracy: 0.01) }
  }

  func testARecordingHasAnEnd() {
    var t = SoundTake()
    for i in 1...40 { t.add(tone(1, 8_000), rate: 8_000, at: Double(i)) }
    XCTAssertEqual(t.seconds, SoundTake.most)
  }

  func testItIsASoundFile() {
    var t = SoundTake()
    t.add([0.5, -1, 2], rate: 16_000, at: 0)
    let d = [UInt8](t.wav)
    XCTAssertEqual(d.count, 44 + 6)
    XCTAssertEqual(String(decoding: d[0..<4] + d[8..<16] + d[36..<40], as: UTF8.self), "RIFFWAVEfmt data")
    XCTAssertEqual(Array(d[4..<8]), [42, 0, 0, 0])
    XCTAssertEqual(Array(d[24..<32]), [0x80, 0x3E, 0, 0, 0, 0x7D, 0, 0])
    // Too loud is cut off, and doesn't wrap around.
    XCTAssertEqual(Array(d[40...]), [6, 0, 0, 0, 0, 0x40, 0x01, 0x80, 0xFF, 0x7F])
  }

  func testNothingCountsBeforeItIsTheGlassesOrAfterTheEnd() {
    let log = SoundLog()
    log.add([0.1], rate: 8_000, at: 1)
    XCTAssertNil(log.firstAt)
    log.hears(true)
    log.add([0.1, 0.1], rate: 8_000, at: 2)
    XCTAssertNotNil(log.firstAt)
    // They dropped out, so this is the iPhone.
    log.hears(false)
    log.add([0.1], rate: 8_000, at: 3)
    log.hears(true)
    log.add([0.1], rate: 8_000, at: 4)
    XCTAssertEqual(log.end(at: 5).samples.count, 3)
    log.hears(true)
    log.add([0.1], rate: 8_000, at: 6)
    XCTAssertEqual(log.end(at: 7).samples.count, 3)
  }

  func testSoundThatStopsBeforeTheEndIsMissing() {
    let log = SoundLog()
    log.hears(true)
    log.add(Array(repeating: 0.1, count: 16_000), rate: 8_000, at: 2)
    let take = log.end(at: 9)
    XCTAssertEqual(take.seconds, 2, accuracy: 0.001)
    XCTAssertEqual(take.missing, 7, accuracy: 0.001)
  }

  func testAGoodResultIsNotReplacedByAWorseOne() {
    var good = MicTest.Result(way: .call, round: .quiet), failed = good, simulated = good
    good.firstSound = 1
    failed.problem = "The glasses aren't there as a headset"
    simulated.firstSound = 0.1
    simulated.simulated = true
    XCTAssertNil(MicTest.keeps(nil, over: failed))
    XCTAssertNil(MicTest.keeps(good, over: good))
    XCTAssertNil(MicTest.keeps(failed, over: good))
    XCTAssertNil(MicTest.keeps(failed, over: failed))
    XCTAssertNil(MicTest.keeps(simulated, over: failed))
    XCTAssertEqual(MicTest.keeps(good, over: failed), "That one didn't work, so the result from before stays. The glasses aren't there as a headset.")
    XCTAssertNotNil(MicTest.keeps(failed, over: simulated))
  }

  func testTheGlassesAreFoundAmongOtherHeadsets() {
    XCTAssertEqual(MicTest.glasses(among: ["Earbuds", "Ray-Ban Display 01AB"], playing: "Earbuds"), 1)
    XCTAssertEqual(MicTest.glasses(among: ["Earbuds", "My glasses"], playing: "My glasses"), 1)
    XCTAssertEqual(MicTest.glasses(among: ["Car"], playing: nil), 0)
    XCTAssertNil(MicTest.glasses(among: [], playing: "Earbuds"))
  }

  // MARK: The screen

  func testAScreenThatGoesAndComesBack() {
    var w = ScreenWatch()
    w.look(true, at: 0)
    XCTAssertNil(w.gone(at: 1))
    w.look(false, at: 1)
    XCTAssertFalse(w.isOn)
    XCTAssertEqual(w.gone(at: 3), 2)
    w.look(true, at: 4)
    w.look(false, at: 10)
    w.look(true, at: 11)
    XCTAssertTrue(w.isOn)
    XCTAssertEqual(w.gone(at: 20), 4)
  }

  // MARK: What it says

  func testWordsCountInTheirOrderAndNotForTheirSpelling() {
    XCTAssertTrue(MicTest.heard("How is the weather in Lisbon?", in: "how is the weather in lisbon") == (6, 6))
    XCTAssertTrue(MicTest.heard("How is the weather in Lisbon?", in: "how's the weather and Lisbon today") == (3, 6))
    XCTAssertTrue(MicTest.heard("one two three", in: "three two one") == (1, 3))
    XCTAssertTrue(MicTest.heard("one two", in: "") == (0, 2))
  }

  func testTextThatStartsOverAfterAPauseIsKept() {
    var p = WrittenPieces()
    for t in ["How", "How long", "How long does it take to walk", "from", "from the castle", "from the castle to the river"] { p.add(t) }
    XCTAssertEqual(p.all, "How long does it take to walk from the castle to the river")
    // The last one may be empty, or have everything.
    var q = p
    q.add("")
    XCTAssertEqual(q.all, p.all)
    p.add("How long does it take to walk from the castle to the river?")
    XCTAssertEqual(p.all, "How long does it take to walk from the castle to the river?")
  }

  func testWordsThatAreWrittenBetterAreNotANewPiece() {
    var p = WrittenPieces()
    for t in ["Which trains", "Which trains go from", "Which trains go", "Which trains go from Lisbon"] { p.add(t) }
    XCTAssertEqual(p.all, "Which trains go from Lisbon")
  }

  func testOnlyTheLockedRoundWaitsForTheLock() {
    for w in MicTest.Way.allCases {
      for r in MicTest.Round.allCases {
        var g = MicTest.Going(way: w, round: r)
        XCTAssertEqual(g.stage, r == .locked ? .lock : .opening)
        g.stage = .say
        XCTAssertTrue(g.detail.contains(r.say))
      }
    }
  }

  func testTheTwoPeopleCanBeToldApart() {
    for r in MicTest.Round.allCases {
      guard let other = r.other else { continue }
      XCTAssertEqual(MicTest.heard(other, in: r.say).heard, 0)
      XCTAssertEqual(MicTest.heard(r.say, in: other).heard, 0)
    }
  }

  func testAResultInWords() {
    var r = MicTest.Result(way: .call, round: .people)
    XCTAssertEqual(r.lines, ["No sound came", "Screen stayed on"])
    r.firstSound = 1.84
    r.rate = 16_000
    r.seconds = 9
    r.text = "which trains go from Lisbon Mike did you call to Porto tomorrow morning"
    r.voice = .fine
    XCTAssertEqual(r.lines, ["First sound after 1.8 s, 16 kHz", "9 of 9 words right, and 4 of 8 from the other person", "Screen stayed on", "Claude's voice: fine"])
    r.missing = 1
    r.screenGone = 3.21
    r.screenBack = false
    XCTAssertEqual(Array(r.lines[1...]), ["1 of 10 s didn't arrive", "9 of 9 words right, and 4 of 8 from the other person", "Screen gone for 3.2 s, and it didn't come back", "Claude's voice: fine"])
    // The toolkit may say that it's on while there's nothing to see.
    r.screenGone = nil
    r.sawScreen = false
    XCTAssertTrue(r.lines.contains("Screen on, but nothing to see on it"))
  }

  func testAProblemComesFirstAndALockedRoundSaysWhenItWasNot() {
    var r = MicTest.Result(way: .camera, round: .locked)
    r.problem = "The camera isn't available"
    XCTAssertEqual(r.lines, ["The camera isn't available", "Screen stayed on", "The iPhone wasn't locked"])
    r.wasLocked = true
    XCTAssertEqual(r.lines.count, 2)
    r.simulated = true
    r.device = "Somebody's glasses"
    XCTAssertEqual(r.lines.first, "Not from real glasses")
    XCTAssertFalse(MicTest.report([r]).contains("Somebody"))
  }

  func testTheReportHasTheNewestOfEachAndNothingThatWasSaid() {
    var old = MicTest.Result(at: Date(timeIntervalSince1970: 1), way: .call, round: .quiet), new = MicTest.Result(at: Date(timeIntervalSince1970: 2), way: .call, round: .quiet)
    old.firstSound = 5
    new.firstSound = 2
    new.rate = 8_000
    new.text = "how is the weather in Lisbon on a secret day"
    let camera = MicTest.Result(way: .camera, round: .locked)
    XCTAssertEqual(MicTest.report([new, old, camera]), """
      Call microphone
      - In a quiet room: First sound after 2 s, 8 kHz. 7 of 8 words right. Screen stayed on

      Camera sound
      - With the iPhone locked: No sound came. Screen stayed on. The iPhone wasn't locked
      """)
    XCTAssertEqual(MicTest.report([]), "")
  }
}
