import Foundation
import XCTest

@testable import ClaudeKit

/// What Claude says out loud, and what it leaves for the display.
final class SpokenWordsOutLoudTests: XCTestCase {
  /// The answer arriving a few letters at a time, the way it really does.
  private func say(_ text: String, _ mode: SpeechMode, step: Int = 3) -> [String] {
    var a = SpokenAnswer(mode), out: [String] = [], at = 0
    while at < text.count {
      at = min(at + step, text.count)
      out += a.next(String(text.prefix(at)), done: false)
    }
    return out + a.next(text, done: true)
  }

  func testShortIsTheFirstSentence() {
    XCTAssertEqual(say("**Paris** is the capital of France. It has 2.1 million people.", .short), ["Paris is the capital of France."])
    XCTAssertEqual(say("Yes. The store on Main Street closes at 9.", .short), ["Yes. The store on Main Street closes at 9."])
    XCTAssertEqual(say("Yes", .short), ["Yes."])
    XCTAssertEqual(say("You have three meetings this afternoon:\n\n- Priya at 2\n- Sam at 3", .short), ["You have three meetings this afternoon.", "It's on your display."])
    XCTAssertEqual(say("```swift\nlet x = 1\n```", .short), ["It's on your display."])
    XCTAssertEqual(say("Paris.", .off), [])
    XCTAssertEqual(say("", .short), [])
  }

  func testTheFirstSentenceDoesNotWaitForTheRest() {
    var a = SpokenAnswer(.short)
    XCTAssertEqual(a.next("It's going to rain until about 3.", done: false), [], "it could be 3.5")
    XCTAssertEqual(a.next("It's going to rain until about 3. Then", done: false), ["It's going to rain until about 3."])
    XCTAssertEqual(a.next("It's going to rain until about 3. Then it clears up. ", done: true), [])
  }

  func testWholeAnswersAreTheUsual() {
    // A name that was made up, with the first line big on the display and more under it.
    let answer = "**Robin is your neighbor.** You two share the garden shed, which you painted last spring."
    XCTAssertEqual(say(answer, .usual), ["Robin is your neighbor.", "You two share the garden shed, which you painted last spring."])
    XCTAssertEqual(say(answer.replacingOccurrences(of: ".** ", with: "**\n\n"), .usual), ["Robin is your neighbor.", "You two share the garden shed, which you painted last spring."])
    // One short line was saved when nobody had picked it. Off never was.
    XCTAssertEqual(SpeechMode.saved(.short, pick: false), .everything)
    XCTAssertEqual(SpeechMode.saved(nil, pick: false), .everything)
    XCTAssertEqual(SpeechMode.saved(.off, pick: false), .off)
    for m in SpeechMode.allCases { XCTAssertEqual(SpeechMode.saved(m, pick: true), m) }
  }

  func testALineThatEndsEarlySaysSo() {
    let long = "The trail starts behind the old mill, " + String(repeating: "goes on past another field, ", count: 12) + "and ends at the lake."
    let line = say(long, .short)
    XCTAssertTrue(long.hasPrefix(line[0].dropLast()), line[0])
    XCTAssertEqual(line.dropFirst(), ["The rest is on your display."])
    XCTAssertEqual(say(long, .everything), [long], "it's one sentence, so it's said to its end")
  }

  func testWhatIsOnlyForReadingIsPointedOut() {
    let table = "| Phone | Price |\n|---|---|\n| One | $5. New |\n| Two | $7 |"
    for step in [1, 7, 1000] {
      XCTAssertEqual(say(table, .everything, step: step), ["It's on your display."])
      XCTAssertEqual(say("Two is the better one. Here they are:\n\n" + table, .everything, step: step), ["Two is the better one.", "Here they are:", "The rest is on your display."])
      XCTAssertEqual(say("Run this:\n```\nls\n```", .everything, step: step), ["Run this:", "The rest is on your display."])
    }
    XCTAssertEqual(say("Here they are:\n" + table, .everything, step: 1000), ["Here they are:", "The rest is on your display."])
    // All they've heard is that it's looking.
    var a = SpokenAnswer(.everything)
    XCTAssertEqual(a.goesOn("I'll look that up."), ["I'll look that up."])
    XCTAssertEqual(a.next("I'll look that up.\n\n" + table, done: true), ["It's on your display."])
  }

  func testTheLineIsWhatItSaysAfterLookingItUp() {
    var a = SpokenAnswer(.short)
    XCTAssertEqual(a.next("I'll check your calendar. One", done: false), ["I'll check your calendar."])
    XCTAssertEqual(a.goesOn("I'll check your calendar. One"), [])
    XCTAssertEqual(a.next("You're free at 3 today.", done: true), ["You're free at 3 today."])
    // Nothing came after the last step, so what it said before is the answer, and they've heard that.
    var b = SpokenAnswer(.short)
    XCTAssertEqual(b.next("You're free at 3 today. I'll double-check.", done: false), ["You're free at 3 today."])
    XCTAssertEqual(b.goesOn("You're free at 3 today. I'll double-check."), [])
    XCTAssertEqual(b.next("You're free at 3 today. I'll double-check.", done: true), [])
    // All of it is said, once, and what comes before a search doesn't wait for what the search finds.
    var c = SpokenAnswer(.everything)
    XCTAssertEqual(c.next("The museum is open today. I'll look up the tickets.", done: false), ["The museum is open today."])
    XCTAssertEqual(c.goesOn("The museum is open today. I'll look up the tickets."), ["I'll look up the tickets."])
    XCTAssertEqual(c.goesOn("The museum is open today. I'll look up the tickets."), [], "the search is over")
    XCTAssertEqual(c.next("The museum is open today. I'll look up the tickets.\n\nThey're $12. Kids", done: false), ["They're $12."])
    XCTAssertEqual(c.next("The museum is open today. I'll look up the tickets.\n\nThey're $12. Kids get in free.", done: true), ["Kids get in free."])
    var off = SpokenAnswer(.off)
    XCTAssertEqual(off.goesOn("I'll look that up."), [])
  }

  func testEverythingSaysEachSentenceOnce() {
    let text = "# Soup\n\nIt's easy. You need **three** things:\n\n1. Onions\n2. Stock, e.g. chicken\n\n```\nmake soup\n```\n\nEnjoy!"
    for step in [1, 4, 1000] {
      XCTAssertEqual(say(text, .everything, step: step), ["Soup.", "It's easy.", "You need three things:", "1. Onions.", "2. Stock, e.g. chicken.", "Enjoy!"])
    }
    let long = say(String(repeating: "This is one sentence of a very long answer. ", count: 60), .everything)
    XCTAssertEqual(long.last, "The rest is on your display.")
    XCTAssertLessThan(long.joined().count, 1600)
  }

  func testSentences() {
    XCTAssertEqual(Spoken.split("Ask Dr. Lee at 3.30 p.m. today. Then call J. Smith. OK?"), ["Ask Dr. Lee at 3.30 p.m. today.", "Then call J. Smith.", "OK?"])
    XCTAssertEqual(Spoken.split("The answer is no. See No. 5 at 6 p.m. Bring it."), ["The answer is no.", "See No. 5 at 6 p.m.", "Bring it."])
    XCTAssertEqual(Spoken.split("“Go.” She left."), ["“Go.”", "She left."])
    XCTAssertEqual(Spoken.split("So did I. We won."), ["So did I.", "We won."])
    let long = Spoken.clipped(String(repeating: "word ", count: 100))
    XCTAssertLessThanOrEqual(long.count, 241)
    XCTAssertTrue(long.hasSuffix("word."))
  }

  func testNothingToReadIsReadOut() {
    XCTAssertEqual(Spoken.aloud("I fixed `total` in /Users/kim/Dev/shop/src/cart.ts"), "I fixed total in cart.ts.")
    XCTAssertEqual(Spoken.aloud("Run `xcodebuild -scheme Shop -destination generic` first."), "Run the code on your display first.")
    XCTAssertEqual(Spoken.aloud("See [the guide](https://example.com/a/b?c=1) or https://www.nytimes.com/x/y."), "See the guide or nytimes.com.")
    XCTAssertEqual(Spoken.aloud("Open 24/7 and/or by phone ✅"), "Open 24/7 and/or by phone.")
    XCTAssertEqual(Spoken.aloud("It takes ~5 minutes — maybe less"), "It takes about 5 minutes, maybe less.")
    XCTAssertEqual(Spoken.aloud("Renamed cart_total in ~/Dev/shop"), "Renamed cart total in shop.")
  }

  func testNews() {
    XCTAssertEqual(Spoken.done("Photo Book", "The login works again. All 40 tests pass.", .short), ["Photo Book is done.", "The login works again."])
    XCTAssertEqual(Spoken.done("family-photos", "", .short), ["family photos is done."])
    // Nobody asked for it just now, and the job isn't on the display.
    let report = String(repeating: "This is one sentence of a very long report. ", count: 60)
    XCTAssertEqual(Spoken.done("Photo Book", "The login works again. All 40 tests pass.", .everything), ["Photo Book is done.", "The login works again.", "All 40 tests pass."])
    XCTAssertLessThan(Spoken.done("Photo Book", report, .everything).joined().count, 450)
    for m in [SpeechMode.short, .everything] {
      for text in [report, "I changed three things:\n\n- The cover", String(repeating: "and on, ", count: 60), "Run this:\n```\nls\n```"] {
        XCTAssertFalse(Spoken.done("Photo Book", text, m).contains { $0.contains("on your display") }, text)
      }
    }
    XCTAssertEqual(Spoken.done("family-photos", "```\ncode\n```", .short), ["family photos is done."])
    XCTAssertEqual(Spoken.needsOK("Photo Book", "Run a command"), ["Photo Book needs your OK to run a command."])
    XCTAssertEqual(Spoken.needsOK("Fix the login bug on the…"), ["Fix the login bug on the needs your OK."])
    XCTAssertEqual(Spoken.asksOK("Fix blurry photos", "Delete the artifact “Trip plan”?"), ["Fix blurry photos needs your OK.", "Delete the artifact “Trip plan”?"])
    XCTAssertEqual(Spoken.asksOK("Fix blurry photos", "Run `git push --force origin main` now?", there: true), ["Fix blurry photos needs your OK.", "Run the code on your display now?", "That one is answered on your phone."])
    XCTAssertEqual(Spoken.asksOK("Fix blurry photos", "Create the page “Yes, allow it”?"), ["Fix blurry photos needs your OK.", "It's on your display."], "the microphone hears this too")
    func missed(_ kind: Notice.Kind, _ line: String?) -> [String] {
      var b = NoticeBook()
      b.take([Notice("a", kind, from: .thread(ProjectSpot("p", "t")), title: "Fix blurry photos", line: line)])
      return Spoken.missed(b)
    }
    XCTAssertEqual(missed(.approval, "Create the page “Yes, allow it”?"), ["Fix blurry photos needs your OK.", "It's on your display."])
    XCTAssertEqual(missed(.question, Array(repeating: "This goes on.", count: 40).joined(separator: " ")).count, 4, "nobody wants all of it read")
    XCTAssertEqual(missed(.failed, "Stopped"), ["Fix blurry photos: stopped."])
    XCTAssertEqual(Spoken.missed(NoticeBook()), ["Nothing new."])
    XCTAssertEqual(Spoken.question("Photo Book", "Which database should I use?", choices: true), ["Photo Book has a question.", "Which database should I use?", "The choices are on your display."])
    XCTAssertEqual(Spoken.reminder(Reminder(text: "call Sam", at: Date())), ["Reminder: call Sam."])
    XCTAssertEqual(Spoken.reminder(Reminder(text: "", at: Date(), timer: true)), ["Time's up."])
    let now = Date()
    let h = DayPlan.HeadsUp(id: "1", title: "Budget review", start: now.addingTimeInterval(600), end: now.addingTimeInterval(4000), with: "Priya", lines: ["You owe Priya: send the pricing sheet, by Friday", "More"])
    XCTAssertEqual(Spoken.headsUp(h, at: now), ["Budget review starts in 10 minutes, with Priya.", "You owe Priya: send the pricing sheet, by Friday."])
  }

  func testItDoesNotAnswerItself() {
    let said = "Tomorrow will be sunny with a high of 71. Cloud cover moves in after dark."
    XCTAssertNil(Spoken.wearer("tomorrow will be sunny with a high", over: said))
    XCTAssertNil(Spoken.wearer("Cloud cover moves in after", over: said))
    XCTAssertNil(Spoken.wearer("Cloud, cover moves in after", over: said), "a pause must not make it a request")
    XCTAssertNil(Spoken.wearer("tomorrow we'll be sunny with a high of 71 cloud cover moves", over: said))
    XCTAssertNil(Spoken.wearer("Ask Claude about it", over: "You can ask Claude about it."))
  }

  func testTheyCanTalkOverIt() {
    let said = "Tomorrow will be sunny with a high of 71. The wind picks up after dark."
    XCTAssertEqual(Spoken.wearer("Claude, stop", over: said), "Claude, stop")
    XCTAssertEqual(Spoken.wearer("tomorrow will be sunny with Claude, stop", over: said), "Claude, stop")
    XCTAssertEqual(Spoken.wearer("tomorrow will be sunny hey Claude what about Sunday?", over: said), "hey Claude what about Sunday?")
    // The name, or a word like it, may come up again in what they want.
    XCTAssertEqual(Spoken.wearer("tomorrow will be sunny with a high of Claude, run it in the cloud", over: said), "Claude, run it in the cloud")
    XCTAssertEqual(Spoken.wearer("tomorrow will be sunny with Claude, ask Claude Code to fix the login", over: said), "Claude, ask Claude Code to fix the login")
    XCTAssertEqual(Spoken.wearer("Claude, stop", over: "Claude can do that for you."), "Claude, stop")
    XCTAssertEqual(Spoken.wearer("ask Claude about it Claude, stop", over: "You can ask Claude about it."), "Claude, stop")
    XCTAssertEqual(Spoken.wearer("could you pass me the salt please", over: said), "could you pass me the salt please", "someone else, so it goes where it always does")
  }
}

/// Against a stand-in for ElevenLabs.
final class ElevenLabsTests: XCTestCase {
  private static let server = """
    const http = require('http');
    http.createServer((q, r) => {
      let b = ''; q.on('data', (d) => b += d); q.on('end', () => {
        const no = (s, d) => { r.writeHead(s, {'content-type': 'application/json'}); r.end(JSON.stringify({detail: d})); };
        if (q.headers['xi-api-key'] !== 'good') return no(401, {type: 'authentication_error', code: 'invalid_api_key', message: 'Invalid API key'});
        if (q.url.includes('missing')) return no(404, {code: 'voice_not_found', message: 'No such voice'});
        const {text, model_id} = JSON.parse(b);
        if (q.url !== '/v1/text-to-speech/v1/stream?output_format=pcm_24000' || model_id !== 'eleven_v4_turbo') return no(400, {message: 'wrong: ' + q.url});
        const n = text.length, sound = Buffer.alloc(n * 2);
        for (let i = 0; i < n; i++) sound.writeInt16LE(i * 100 - 16384, i * 2);
        r.writeHead(200, {'content-type': 'audio/pcm'});
        r.write(sound.subarray(0, 3));
        setTimeout(() => { r.write(sound.subarray(3, 8)); setTimeout(() => r.end(sound.subarray(8)), 20); }, 20);
      });
    }).listen(0, '127.0.0.1', function () { console.log(this.address().port); });
    process.stdin.on('end', () => process.exit()).resume();
    """

  private var process: Process?
  private func start() throws -> URL {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["node", "-e", Self.server]
    p.standardOutput = out
    p.standardInput = Pipe()
    p.standardError = FileHandle.nullDevice
    try p.run()
    process = p
    let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !port.isEmpty else { throw XCTSkip("This needs node") }
    return URL(string: "http://127.0.0.1:\(port)")!
  }
  override func tearDown() { process?.terminate() }

  private static func hear(_ c: ElevenLabs, _ text: String, _ voice: String = "v1") async throws -> [Float] {
    var all: [Float] = []
    for try await s in c.speak(text, voice: voice) { all += s }
    return all
  }

  func testSoundComesInWholeSamples() async throws {
    let c = ElevenLabs(key: "good", baseURL: try start())
    c.getReady()
    async let a = Self.hear(c, "Hello there."), b = Self.hear(c, "And a longer one.")
    let (one, two) = try await (a, b)
    XCTAssertEqual(one, (0..<12).map { Float($0 * 100 - 16384) / 32768 })
    XCTAssertEqual(two.count, 17)
  }

  func testProblemsAreSaidPlainly() async throws {
    let url = try start()
    do { _ = try await Self.hear(ElevenLabs(key: "bad", baseURL: url), "Hi"); XCTFail() } catch let e as SpeechError {
      XCTAssertTrue(e.badKey)
      XCTAssertTrue(e.description.contains("didn't accept that key"))
    }
    do { _ = try await Self.hear(ElevenLabs(key: "good", baseURL: url), "Hi", "missing"); XCTFail() } catch let e as SpeechError {
      XCTAssertFalse(e.badKey)
      XCTAssertTrue(e.description.contains("My Voices"))
    }
    do { _ = try await Self.hear(ElevenLabs(key: "good", baseURL: URL(string: "http://127.0.0.1:9")!), "Hi"); XCTFail() } catch let e as SpeechError {
      XCTAssertEqual(e.status, 0)
    }
  }

  func testErrorsFromTheirDocs() {
    func say(_ status: Int, _ json: String) -> SpeechError { .from(status: status, body: Data(json.utf8)) }
    XCTAssertTrue(say(402, #"{"detail":{"code":"insufficient_credits","message":"x"}}"#).description.contains("out of ElevenLabs credits"))
    let quota = say(401, #"{"detail":{"status":"quota_exceeded","message":"x"}}"#)
    XCTAssertTrue(quota.description.contains("credits"))
    XCTAssertFalse(quota.badKey, "the key is fine")
    let scope = say(401, #"{"detail":{"status":"missing_permissions","message":"x"}}"#)
    XCTAssertTrue(scope.description.contains("isn't allowed"))
    XCTAssertFalse(scope.badKey)
    XCTAssertTrue(say(403, #"{"detail":{"code":"subscription_required","message":"x"}}"#).description.contains("paid"))
    XCTAssertTrue(say(402, #"{"detail":{"code":"paid_plan_required","message":"Free users cannot use library voices via the API."}}"#).description.contains("paid"))
    XCTAssertTrue(say(429, "").description.contains("busy"))
    XCTAssertEqual(say(422, #"{"detail":"Text is empty"}"#).description, "ElevenLabs says: Text is empty")
  }
}
