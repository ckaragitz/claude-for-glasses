import Foundation
import XCTest

@testable import ClaudeKit

/// Stands in for the key's engine, and keeps what it was asked.
private final class KeyChat: ChatAnswering, @unchecked Sendable {
  let asked = LockedBox<[(String, String?)]>([])
  let broken: Bool
  init(broken: Bool = false) { self.broken = broken }
  func ask(_ text: String, photo: Data?, context: String?) -> AsyncStream<HudEvent> {
    asked.value.append((text, context))
    let broken = broken
    return AsyncStream { c in
      if broken {
        c.yield(.error("The key was turned off.", retryable: false))
        return c.finish()
      }
      c.yield(.text("Key: \(text)"))
      c.yield(.spent(0.01))
      c.yield(.done(stopReason: "end_turn", elapsedMs: 1))
      c.finish()
    }
  }
  func describe(_ photo: Data, about: String) async throws -> (text: String, cost: Double) { ("Key saw it", 0.02) }
  func reset() async {}
}

/// Your own computer answers chat on your Claude plan, and the key steps in when it can't.
final class MacChatTests: XCTestCase {
  private func mac(token: String = CodeServer.token) throws -> CodeServerClient {
    try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: token))
  }
  /// Nothing listens here.
  private let asleep = CodeServerClient(url: "http://127.0.0.1:9", token: "x")!

  private func ask(_ c: MacChat, _ q: String, photo: Data? = nil, context: String? = nil) async -> (feed: Feed, spent: Double) {
    var feed = Feed(), spent = 0.0
    for await e in c.ask(q, photo: photo, context: context) {
      feed.apply(e)
      if case .spent(let d) = e { spent += d }
    }
    return (feed, spent)
  }

  func testTheMacAnswersForFreeAndRemembersTheConversation() async throws {
    let key = KeyChat()
    let c = MacChat(computers: [try mac()], key: key)
    let one = await ask(c, "boil an egg", photo: Data([1, 2, 3]), context: "it is noon")
    XCTAssertEqual(one.feed.text, "From your Mac: boil an egg. Heard 0 before, with a photo, knowing it is noon.")
    XCTAssertTrue(one.feed.done)
    XCTAssertEqual(one.spent, 0)
    XCTAssertEqual(one.feed.note, "Answered on your Claude plan")
    let two = await ask(c, "and hard boiled")
    XCTAssertTrue(two.feed.text.contains("Heard 1 before"))
    await c.reset()
    let three = await ask(c, "something new")
    XCTAssertTrue(three.feed.text.contains("Heard 0 before"))
    XCTAssertTrue(key.asked.value.isEmpty)
  }

  func testTheKeyTakesOverWithTheConversationAndHandsItBack() async throws {
    let key = KeyChat()
    let c = MacChat(computers: [try mac()], key: key)
    _ = await ask(c, "first")
    // The plan's limit is reached: nothing was shown, so the key answers, knowing what was said.
    let second = await ask(c, "no answer please", context: "it is noon")
    XCTAssertEqual(second.feed.text, "Key: no answer please")
    XCTAssertNil(second.feed.error)
    XCTAssertNil(second.feed.note)
    XCTAssertGreaterThan(second.spent, 0)
    let told = try XCTUnwrap(key.asked.value.last?.1)
    XCTAssertTrue(told.contains("Wearer: first") && told.contains("From your Mac: first") && told.contains("it is noon"))
    // They went on after all. The key forgets that one, so it's told again what came before it.
    await c.takeBack()
    _ = await ask(c, "no answer please, tonight")
    let again = try XCTUnwrap(key.asked.value.last?.1)
    XCTAssertTrue(again.contains("Wearer: first") && !again.contains("no answer"), again)
    // It was there for that one, so it isn't told again.
    _ = await ask(c, "no answer again")
    XCTAssertNil(key.asked.value.last?.1)
    let back = await ask(c, "fourth")
    XCTAssertTrue(back.feed.text.contains("Heard 3 before"))
  }

  func testAsleepGoesToTheKeyQuickly() async throws {
    let key = KeyChat()
    let started = Date()
    let r = await ask(MacChat(computers: [asleep], key: key), "hello")
    XCTAssertEqual(r.feed.text, "Key: hello")
    XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    let any = await ask(MacChat(computers: [asleep, try mac()], key: key), "hello")
    XCTAssertTrue(any.feed.text.hasPrefix("From your Mac"))
  }

  func testNoKeyMeansSayingWhyInsteadOfSpending() async throws {
    let only = await ask(MacChat(computers: [asleep], key: nil), "hello")
    XCTAssertEqual(only.feed.error, "Not connected. Your computer isn't answering. It may be asleep or closed.")
    XCTAssertTrue(only.feed.retryable)
    let key = KeyChat()
    let capped = MacChat(computers: [try mac()], key: key)
    await capped.setPlanOnly(true)
    let r = await ask(capped, "no answer please")
    XCTAssertTrue(r.feed.error?.contains("plan's limit") == true && r.feed.error?.contains("won't be used") == true)
    let ok = await ask(capped, "still works")
    XCTAssertTrue(ok.feed.text.hasPrefix("From your Mac"))
    XCTAssertTrue(key.asked.value.isEmpty)
  }

  func testEachKindOfQuestionGoesWhereItsBest() async throws {
    let key = KeyChat()
    let c = MacChat(computers: [try mac()], key: key)
    await c.setRoutes([.chat: [.remote, .local]])
    let words = await ask(c, "hello"), photo = await ask(c, "what is it", photo: Data([1]))
    XCTAssertEqual(words.feed.text, "Key: hello")
    XCTAssertTrue(photo.feed.text.hasPrefix("From your Mac") && photo.feed.text.contains("Heard 1 before"), "the same conversation")
    // Everything in one place, and only there.
    await c.setRoutes([.chat: [.local], .look: [.local]])
    let local = await ask(c, "and now")
    XCTAssertTrue(local.feed.text.hasPrefix("From your Mac"))
    let off = MacChat(computers: [asleep], key: key)
    await off.setRoutes([.chat: [.local]])
    let said = await ask(off, "hello")
    XCTAssertEqual(said.feed.error, Unavailable.notConnected.description)
    XCTAssertEqual(key.asked.value.count, 1)
  }

  func testTheMacStandsInForTheKey() async throws {
    let c = MacChat(computers: [try mac()], key: KeyChat(broken: true))
    await c.setRoutes([.chat: [.remote, .local]])
    let r = await ask(c, "hello")
    XCTAssertTrue(r.feed.text.hasPrefix("From your Mac"))
    XCTAssertNil(r.feed.error)
    let none = MacChat(computers: [asleep], key: KeyChat(broken: true))
    await none.setRoutes([.chat: [.remote, .local]])
    let why = await ask(none, "hello")
    XCTAssertEqual(why.feed.error, "The key was turned off.")
  }

  func testTheQuickerPlaceIsTheDefault() async throws {
    var p = Places()
    XCTAssertEqual(p.order(for: .chat), [.local, .remote])
    p.timed[.chat] = [.local: 1.4, .remote: 0.9]
    p.timed[.look] = [.local: 2.0, .remote: 1.9]
    XCTAssertEqual(p.order(for: .chat), [.remote, .local])
    XCTAssertEqual(p.place(for: .look), .local, "too close to notice")
    p.choose(.local, for: .chat)
    XCTAssertEqual(p.place(for: .chat), .local)
    p.choose(.remote, for: .chat)
    XCTAssertTrue(p.chosen.isEmpty, "that's the default, so it isn't a choice of theirs")
    p.choose(.remote, for: .files)
    p.all = .local
    XCTAssertEqual(p.order(for: .files), [.local])
    let back = try JSONDecoder().decode(Places.self, from: JSONEncoder().encode(p))
    XCTAssertEqual(back, p)
    let timed = await firstWords(KeyChat(), asking: ["a", "b", "c"]), failed = await firstWords(KeyChat(broken: true), asking: ["a"])
    XCTAssertNotNil(timed.seconds)
    XCTAssertEqual(timed.cost, 0.03, accuracy: 0.001)
    XCTAssertNil(failed.seconds)
  }

  func testQuestionsThatNeedTheWeb() async throws {
    for q in ["What's the weather like tomorrow?", "who won the game last night", "is the pharmacy open now", "What's the latest on the election", "look up Rosa Parks"] { XCTAssertEqual(Work.of(q, photo: false), .web, q) }
    for q in ["How long do I boil an egg?", "what's a good opening line", "explain photosynthesis", "who was Rosa Parks", "what's a train of thought"] { XCTAssertEqual(Work.of(q, photo: false), .chat, q) }
    XCTAssertEqual(Work.of("what's the weather like here", photo: true), .look)
    XCTAssertEqual(Work.of("what's the weather", photo: false, web: false), .chat)
    let c = MacChat(computers: [try mac()], key: KeyChat())
    await c.setRoutes([.web: [.remote, .local]])
    let web = await ask(c, "what's the weather"), plain = await ask(c, "boil an egg")
    XCTAssertEqual(web.feed.text, "Key: what's the weather")
    XCTAssertTrue(plain.feed.text.hasPrefix("From your Mac"))
  }

  func testEmailStaysWithTheirComputer() async throws {
    for q in ["Do I have any new emails?", "check my inbox", "emails from Sam", "who emailed me today", "did Sam reply to my email", "any new emails I need to reply to"] { XCTAssertTrue(Work.isMail(q), q) }
    for q in ["how do I write an email to my boss", "please reply to my last email", "what's an email server", "boil an egg"] { XCTAssertFalse(Work.isMail(q), q) }
    // Nothing else in the app takes them first.
    for q in ["any new emails", "check my inbox", "open my inbox", "read my latest email", "emails from Sam"] { XCTAssertEqual(VoiceRouter.route(q), .ask(q)) }
    // It's asked there first, even when the key is quicker.
    let key = KeyChat()
    let c = MacChat(computers: [try mac()], key: key)
    await c.setRoutes([.chat: [.remote, .local]])
    let mail = await ask(c, "any new emails")
    XCTAssertTrue(mail.feed.text.hasPrefix("From your Mac: any new emails"))
    // So is what comes right after it, which may be about the same email.
    let more = await ask(c, "what else did it say")
    XCTAssertTrue(more.feed.text.hasPrefix("From your Mac: what else did it say. Heard 1 before"))
    // The key's engine searches the web, so it only hears that there was an answer.
    await c.reset()
    _ = await ask(c, "any new emails")
    await c.setRoutes([.chat: [.remote]])
    _ = await ask(c, "boil an egg")
    await c.setRoutes([.chat: [.remote, .local]])
    let told = try XCTUnwrap(key.asked.value.last?.1)
    XCTAssertTrue(told.contains("Wearer: any new emails") && told.contains("answered from their email"))
    XCTAssertFalse(told.contains("From your Mac"))
    // Their computer still gets it, marked.
    let next = await ask(c, "any other new emails")
    XCTAssertTrue(next.feed.text.contains("Heard 2 before"))
    // Everything in the other place is their choice.
    await c.setRoutes([.chat: [.remote]])
    let remote = await ask(c, "any new emails")
    XCTAssertEqual(remote.feed.text, "Key: any new emails")
  }

  func testNothingSetUpSaysSo() async throws {
    var feed = Feed()
    for await e in NotSetUp().ask("hello", photo: nil, context: nil) { feed.apply(e) }
    XCTAssertEqual(feed.error, Unavailable.notSetUp.description)
    do {
      _ = try await MacAgents(computers: [asleep], key: nil, autoApprove: false).start("make a deck", with: nil)
      XCTFail("Nobody was there to do it")
    } catch { XCTAssertEqual((error as? Unavailable)?.description, Unavailable.notConnected.description) }
  }

  func testWrongPairingFallsBackAndACutOffAnswerIsntPassedOff() async throws {
    let key = KeyChat()
    let wrong = await ask(MacChat(computers: [try mac(token: "not-the-right-token-000")], key: key), "hello")
    XCTAssertEqual(wrong.feed.text, "Key: hello")
    let half = await ask(MacChat(computers: [try mac()], key: key), "cut off")
    XCTAssertNotNil(half.feed.error)
    XCTAssertEqual(key.asked.value.count, 1)
  }

  func testOneThatCantAnswerDoesntHideOneThatCan() async throws {
    let key = KeyChat()
    let c = MacChat(computers: [try mac(token: "not-the-right-token-000"), asleep, try mac()], key: key)
    let r = await ask(c, "hello")
    XCTAssertTrue(r.feed.text.hasPrefix("From your Mac"))
    XCTAssertNil(r.feed.error)
    // From then on it goes straight to the one that worked.
    let started = Date()
    _ = await ask(c, "again")
    XCTAssertLessThan(Date().timeIntervalSince(started), 0.9)
    XCTAssertTrue(key.asked.value.isEmpty)
  }

  func testRememberingAPhoto() async throws {
    let key = KeyChat()
    let seen = try await MacChat(computers: [try mac()], key: key).describe(Data([1]), about: "my parking spot")
    XCTAssertTrue(seen.text.contains("Remember my parking spot"))
    XCTAssertEqual(seen.cost, 0)
    let other = try await MacChat(computers: [asleep], key: key).describe(Data([1]), about: "")
    XCTAssertEqual(other.text, "Key saw it")
  }
}
