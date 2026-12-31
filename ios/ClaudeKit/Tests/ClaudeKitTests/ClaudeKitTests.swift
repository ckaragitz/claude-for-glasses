import Foundation
import XCTest

@testable import ClaudeKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Starts relay/test/serve-fake.ts (a stand-in for the Claude API) once for all tests.
enum FakeAPI {
  nonisolated(unsafe) static var process: Process?
  nonisolated(unsafe) static var cached: URL?

  static func url() throws -> URL {
    if let u = cached { return u }
    if let env = ProcessInfo.processInfo.environment["FAKE_ANTHROPIC_URL"], let u = URL(string: env) {
      cached = u
      return u
    }
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
    let relay = repo.appendingPathComponent("relay")
    let tsx = relay.appendingPathComponent("node_modules/.bin/tsx")
    guard FileManager.default.fileExists(atPath: tsx.path) else {
      throw XCTSkip("Run `npm install` in relay/ to get the fake Claude API")
    }
    let p = Process()
    p.executableURL = tsx
    p.arguments = ["test/serve-fake.ts"]
    p.currentDirectoryURL = relay
    let out = Pipe()
    p.standardOutput = out
    p.standardInput = Pipe()
    try p.run()
    process = p
    var line = Data()
    while true {
      let b = out.fileHandleForReading.readData(ofLength: 1)
      if b.isEmpty || b == Data("\n".utf8) { break }
      line.append(b)
    }
    guard let u = URL(string: String(decoding: line, as: UTF8.self)) else { throw XCTSkip("Fake API did not start") }
    cached = u
    return u
  }

  static func requests() async throws -> [JSON] {
    var req = URLRequest(url: try url().appendingPathComponent("__requests"))
    req.httpMethod = "GET"
    let data: Data = try await withCheckedThrowingContinuation { c in
      URLSession.shared.dataTask(with: req) { d, _, e in
        if let e { c.resume(throwing: e) } else { c.resume(returning: d ?? Data()) }
      }.resume()
    }
    return try JSON.parse(data).array ?? []
  }
}

func collect(_ stream: AsyncStream<HudEvent>, timeout: Double = 10) async -> [HudEvent] {
  await withTaskGroup(of: [HudEvent]?.self) { group in
    group.addTask {
      var all: [HudEvent] = []
      for await e in stream { all.append(e) }
      return all
    }
    group.addTask {
      try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
      return nil
    }
    let first = await group.next()!
    group.cancelAll()
    return first ?? []
  }
}

final class ChatEngineTests: XCTestCase {
  func testStreamsThinkingSearchAndAnswer() async throws {
    let config = ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url())
    let engine = ChatEngine(config: config)
    let events = await collect(engine.ask("Will it rain?"))
    var feed = Feed()
    for e in events { feed.apply(e) }

    XCTAssertEqual(feed.text, "Sunny, high of 71°F.")
    XCTAssertEqual(feed.thinking, "Checking the forecast.")
    XCTAssertEqual(feed.phase, .done)
    XCTAssertTrue(feed.done)
    XCTAssertEqual(feed.sources.map(\.domain), ["weather.gov", "radar.example.com"])
    XCTAssertTrue(events.contains(.step(id: "srvtoolu_1", status: .start, icon: .search, label: "Searching the web", detail: "weather today")))
    XCTAssertTrue(events.contains(.step(id: "srvtoolu_1", status: .end, icon: .search, label: "Found 3 results", detail: nil)))

    // The request: straight to Anthropic with the wearer's key, no Meta in the loop.
    let reqs = try await FakeAPI.requests().filter { $0["path"]?.string == "/v1/messages" }
    let last = try XCTUnwrap(reqs.last)
    XCTAssertEqual(last["headers"]?["x-api-key"]?.string, "sk-test")
    XCTAssertEqual(last["headers"]?["anthropic-version"]?.string, "2026-10-21")
    XCTAssertEqual(last["headers"]?["anthropic-beta"]?.string, "server-side-fallback-2026-07-01")
    let body = try XCTUnwrap(last["body"])
    XCTAssertEqual(body["model"]?.string, ClaudeConfig(apiKey: "").model)
    XCTAssertEqual(body["thinking"]?["display"]?.string, "summarized")
    XCTAssertEqual(body["fallbacks"]?.string, "default")
    XCTAssertEqual(body["tools"]?[0]?["type"]?.string, "web_search_20260318")

    // History keeps the full assistant content (thinking signature included).
    let history = await engine.messages
    XCTAssertEqual(history.count, 2)
    XCTAssertEqual(history[1]["content"]?[0]?["signature"]?.string, "sig")
    XCTAssertEqual(history[1]["content"]?[1]?["input"]?["query"]?.string, "weather today")
  }

  /// "I'll look that up." and what it found are two paragraphs. A sentence with a source in it comes in pieces, and stays one.
  func testWhatItFoundIsANewParagraph() {
    func start(_ i: Int, _ block: JSON) -> JSON { ["type": "content_block_start", "index": .int(i), "content_block": block] }
    func text(_ i: Int, _ t: String) -> [JSON] { [start(i, ["type": "text", "text": ""]), ["type": "content_block_delta", "index": .int(i), "delta": ["type": "text_delta", "text": .string(t)]]] }
    func read(_ events: [JSON], goesOn: Bool = false) -> String {
      var m = MessageAccumulator(goesOn: goesOn), feed = Feed()
      for e in events { for h in m.consume(e) { feed.apply(h) } }
      return feed.text
    }
    let search = [start(1, ["type": "server_tool_use", "id": "s1", "name": "web_search"]), ["type": "content_block_stop", "index": 1] as JSON]
    XCTAssertEqual(read(text(0, "I'll look that up.") + search + text(2, "It closes at 5, ") + text(3, "says the museum.")), "I'll look that up.\n\nIt closes at 5, says the museum.")
    XCTAssertEqual(read([start(0, ["type": "thinking"])] + search + text(2, "It closes at 5.")), "It closes at 5.")
    XCTAssertEqual(read(text(0, "It closes at 5."), goesOn: true), "\n\nIt closes at 5.")
  }

  func testPhotoIsSentAsImageBlock() async throws {
    let engine = ChatEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()))
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
    let events = await collect(engine.ask("What is this?", photo: jpeg))
    XCTAssertEqual(events.first, .phase(.thinking, "Looking"))
    let reqs = try await FakeAPI.requests().filter { $0["path"]?.string == "/v1/messages" }
    let content = try XCTUnwrap(reqs.last?["body"]?["messages"]?[0]?["content"])
    XCTAssertEqual(content[0]?["type"]?.string, "image")
    XCTAssertEqual(content[0]?["source"]?["data"]?.string, jpeg.base64EncodedString())
    XCTAssertEqual(content[1]?["text"]?.string, "What is this?")
  }

  func testAPIErrorIsFriendly() async throws {
    let config = ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url().appendingPathComponent("nope"))
    let events = await collect(ChatEngine(config: config).ask("hi"))
    guard case .error(let message, _)? = events.last else { return XCTFail("expected an error, got \(events)") }
    XCTAssertFalse(message.isEmpty)
  }
}

final class AgentEngineTests: XCTestCase {
  func testRunWithApprovalAndDelete() async throws {
    let saved = LockedBox<AgentSetup?>(nil)
    let engine = AgentEngine(
      config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()),
      settings: AgentSettings(approvalTimeout: 5), setup: nil, saveSetup: { saved.value = $0 })
    let run = try await engine.start("fix the failing tests")
    XCTAssertEqual(saved.value?.agentId, "agent_fake")
    XCTAssertEqual(saved.value?.environmentId, "env_fake")

    var feed = Feed()
    var approved = false
    for await e in run.events {
      feed.apply(e)
      if case .approval(let a) = e, !approved {
        approved = true
        XCTAssertEqual(a.code, "rm -rf build && npm test")
        XCTAssertEqual(a.action, "Run a command")
        await run.decide(a.id, allow: true)
      }
      if case .files(let made) = e {
        // Only what the agent made, not what it was given.
        XCTAssertEqual(made, [MadeFile(id: "file_deck", name: "Fall launch.pptx")])
        let bytes = try await run.download(made[0])
        XCTAssertEqual(bytes, Data("a deck".utf8))
        break
      }
    }
    XCTAssertTrue(approved)
    XCTAssertEqual(feed.text, "All tests pass.")
    XCTAssertEqual(feed.phase, .done)
    await run.dismiss()

    let reqs = try await FakeAPI.requests()
    let agent = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/agents" })
    XCTAssertEqual(agent["headers"]?["anthropic-beta"]?.string, "managed-agents-2026-04-01")
    // Every tool is on by default, and the sandbox can reach the web.
    XCTAssertEqual(agent["body"]?["tools"]?[0]?["default_config"]?["enabled"]?.bool, true)
    XCTAssertEqual(agent["body"]?["tools"]?[0]?["configs"]?[0]?["enabled"]?.bool, true)
    XCTAssertEqual(agent["body"]?["tools"]?[0]?["configs"]?[1]?["enabled"]?.bool, true)
    let env = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/environments" })
    XCTAssertEqual(env["body"]?["config"]?["networking"]?["type"]?.string, "unrestricted")
    let confirm = try XCTUnwrap(reqs.last { $0["body"]?["events"]?[0]?["type"]?.string == "user.tool_confirmation" })
    XCTAssertEqual(confirm["body"]?["events"]?[0]?["result"]?.string, "allow")
    let stream = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/sessions/sesn_fake/events/stream" })
    XCTAssertEqual(stream["query"]?.string, "?event_deltas%5B%5D=agent.message")
    XCTAssertEqual(agent["body"]?["skills"]?.array?.compactMap { $0["skill_id"]?.string }, ["skill_studio", "pptx", "docx", "xlsx", "pdf"])
    XCTAssertEqual(saved.value?.studioId, "skill_studio")
    let skill = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/skills" })
    let sent = skill["body"]?["files"]?.array?.compactMap(\.string) ?? []
    for f in ["SKILL.md", "deck.py", "doc.py", "page.py", "style.py", "icons.json"] { XCTAssertTrue(sent.contains("glasses-studio/\(f)"), f) }
    let listed = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/files" })
    XCTAssertEqual(listed["query"]?.string, "?scope_id=sesn_fake")
    XCTAssertNotNil(reqs.last { $0["method"]?.string == "DELETE" && $0["path"]?.string == "/v1/files/file_deck" })
    // Dismissing deletes the session on Anthropic's side.
    XCTAssertNotNil(reqs.last { $0["method"]?.string == "DELETE" && $0["path"]?.string == "/v1/sessions/sesn_fake" })
  }

  func testAutoModeAllowsWithoutAsking() async throws {
    let engine = AgentEngine(
      config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()),
      settings: AgentSettings(autoApprove: true, deleteWhenDismissed: false),
      setup: AgentSetup(agentId: "agent_fake", environmentId: "env_fake", webAccess: false, model: "claude-opus-5-5"),
      saveSetup: { _ in })
    let run = try await engine.start("run the tests")
    var sawApproval = false
    var notes: [String] = []
    for await e in run.events {
      if case .approval = e { sawApproval = true }
      if case .note(let n) = e { notes.append(n) }
      if case .done = e { break }
    }
    XCTAssertFalse(sawApproval)
    XCTAssertTrue(notes.contains { $0.hasPrefix("Auto mode allowed") })
    await run.dismiss()
  }
}

final class StudioTests: XCTestCase {
  private func engine(key: String = "sk-test", setup: AgentSetup? = nil, saved: LockedBox<AgentSetup?>) throws -> AgentEngine {
    AgentEngine(config: ClaudeConfig(apiKey: key, baseURL: try FakeAPI.url()), settings: AgentSettings(deleteWhenDismissed: false),
                setup: setup, saveSetup: { saved.value = $0 })
  }

  func testADeckIsReviewedAndImproved() async throws {
    let run = try await engine(saved: .init(nil)).make(
      makePrompt(.slides, request: "a deck", notes: nil, inCowork: false), rubric: try XCTUnwrap(makeRubric(.slides)), brand: nil)
    var labels: [String] = []
    var feed = Feed()
    for await e in run.events {
      feed.apply(e)
      if case .phase(_, let l) = e { labels.append(l) }
      if case .files = e { break }
    }
    XCTAssertEqual(labels.filter { $0 == "Checking the work" }.count, 2)
    XCTAssertTrue(labels.contains("Making it better"))
    XCTAssertEqual(feed.text, "Your deck is ready.")
    await run.dismiss()
    // The job goes out as an outcome with a rubric, and not also as a message.
    let sent = try await FakeAPI.requests().compactMap { $0["body"]?["events"]?[0] }
    let job = try XCTUnwrap(sent.last { $0["type"]?.string == "user.define_outcome" })
    XCTAssertEqual(job["rubric"]?["type"]?.string, "text")
    XCTAssertTrue(job["description"]?.string?.contains("glasses-studio") == true)
  }

  func testAnUpdateKeepsTheSameSkill() async throws {
    let saved = LockedBox<AgentSetup?>(nil)
    let old = AgentSetup(agentId: "a", environmentId: "e", webAccess: false, model: "claude-opus-5-5", revision: 1, studioId: "skill_old")
    let now = try await engine(setup: old, saved: saved).prepare()
    XCTAssertEqual(now.studioId, "skill_old")
    XCTAssertEqual(now.agentId, "agent_fake")
  }

  func testTheWebCanBeTurnedOff() async throws {
    let e = AgentEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), settings: AgentSettings(webAccess: false), setup: nil, saveSetup: { _ in })
    _ = try await e.prepare()
    let reqs = try await FakeAPI.requests()
    let agent = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/agents" && $0["method"]?.string == "POST" })
    XCTAssertEqual(agent["body"]?["tools"]?[0]?["configs"]?.array?.compactMap { $0["enabled"]?.bool }, [false, false])
    let env = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/environments" && $0["method"]?.string == "POST" })
    XCTAssertEqual(env["body"]?["config"]?["networking"]?["type"]?.string, "limited")
  }

  func testWithoutCustomSkillsAgentsStillWork() async throws {
    let now = try await engine(key: "sk-no-skills", saved: .init(nil)).prepare()
    XCTAssertNil(now.studioId)
    XCTAssertEqual(now.agentId, "agent_fake")
  }

  func testOnlyFinishedFilesAreReviewed() {
    for k in Handoff.allCases { XCTAssertEqual(makeRubric(k) != nil, [.slides, .document, .design].contains(k)) }
  }
}

final class DemoAndMarkdownTests: XCTestCase {
  func testDemoChatAnswers() async {
    var feed = Feed()
    for e in await collect(DemoChat(speed: 50).ask("weather today?")) { feed.apply(e) }
    XCTAssertTrue(feed.text.contains("71°"))
    XCTAssertEqual(feed.sources.count, 2)
    XCTAssertTrue(feed.done)
  }

  func testDemoAgentAsksThenReports() async throws {
    let run = try await DemoAgents(speed: 50).start("fix the date bug")
    var feed = Feed()
    for await e in run.events {
      feed.apply(e)
      if case .approval(let a) = e { await run.decide(a.id, allow: true) }
      if case .done = e { break }
    }
    XCTAssertTrue(feed.text.contains("48 pass"))
  }

  func testMarkdownBlocks() {
    let md = "**Sunny, 64°F** now.\n\n- Rain: low\n- Wind: *light*\n\n```shell\ndu -ah .\n```\n\nDone."
    XCTAssertEqual(parseMarkdown(md), [
      .paragraph("**Sunny, 64°F** now."), .bullet("Rain: low"), .bullet("Wind: *light*"),
      .code("du -ah .", lang: "shell"), .paragraph("Done."),
    ])
    XCTAssertEqual(plainInline("**Sunny** and *light* with `du`"), "Sunny and light with du")
    XCTAssertEqual(keyFact(md), "Sunny, 64°F")
    // Streaming-safe: an unfinished fence is still code.
    XCTAssertEqual(parseMarkdown("Try:\n```sh\nls -la"), [.paragraph("Try:"), .code("ls -la", lang: "sh")])
    let long = String(repeating: "This is a sentence. ", count: 40)
    XCTAssertGreaterThan(paginate(parseMarkdown(long)).count, 2)
  }
}

final class LockedBox<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var v: T
  init(_ v: T) { self.v = v }
  var value: T {
    get { lock.withLock { v } }
    set { lock.withLock { v = newValue } }
  }
}
