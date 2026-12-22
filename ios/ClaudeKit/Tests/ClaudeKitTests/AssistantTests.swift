import Foundation
import XCTest

@testable import ClaudeKit

final class VoiceRouterTests: XCTestCase {
  func testKnowsWhenItsBeingTalkedTo() {
    XCTAssertEqual(VoiceRouter.addressed("Claude, what's the weather?"), "what's the weather?")
    XCTAssertEqual(VoiceRouter.addressed("Hey cloud look into the auth middleware"), "look into the auth middleware")
    XCTAssertEqual(VoiceRouter.addressed("Claude"), "")
    XCTAssertEqual(VoiceRouter.addressed("Cloud, take notes"), "take notes")
    for other in ["Cloud storage is expensive", "I was telling Claude about it", "Claudette, over here", "what's the weather"] {
      XCTAssertNil(VoiceRouter.addressed(other), other)
    }
  }

  func testApprovalsNeedTheWholePhrase() {
    var c = VoiceContext()
    c.approvalUp = true
    c.runUp = true
    XCTAssertEqual(VoiceRouter.route("Allow it.", c), .approve(true))
    XCTAssertEqual(VoiceRouter.route("no, don't", c), .approve(false))
    XCTAssertEqual(VoiceRouter.route("allow me to explain", c), .followUp("allow me to explain"))
    c.assistantOn = true
    XCTAssertEqual(VoiceRouter.route("yes", c), .confirmByTap, "other people may be talking")
    XCTAssertEqual(VoiceRouter.route("yes"), .ask("yes"))
  }

  func testAnswersQuestions() {
    var c = VoiceContext()
    c.options = ["Keep the old API", "Remove it"]
    XCTAssertEqual(VoiceRouter.route("the second one", c), .answer("Remove it"))
    XCTAssertEqual(VoiceRouter.route("let's keep the old API", c), .answer("Keep the old API"))
    XCTAssertEqual(VoiceRouter.route("neither, rename it", c), .answer("neither, rename it"))
    XCTAssertEqual(VoiceRouter.route("stop", c), .stop)
  }

  func testSendsWorkToTheRightPlace() {
    var c = VoiceContext()
    c.codeReady = true
    c.lookOn = true
    c.agents = ["Research"]
    c.targets = ["My Mac", "Coding agent"]
    XCTAssertEqual(VoiceRouter.route("can you look into this middleware for auth", c), .code("can you look into this middleware for auth", cloud: false))
    XCTAssertEqual(VoiceRouter.route("fix the cloud upload bug", c), .code("fix the cloud upload bug", cloud: false))
    XCTAssertEqual(VoiceRouter.route("fix the upload bug in the cloud", c), .code("fix the upload bug", cloud: true))
    XCTAssertEqual(VoiceRouter.route("ask Research to compare carry-on bags", c), .agent(task: "compare carry-on bags", name: "Research"))
    XCTAssertEqual(VoiceRouter.route("start an agent to plan a Lisbon trip", c), .agent(task: "plan a Lisbon trip", name: nil))
    XCTAssertEqual(VoiceRouter.route("switch to my mac", c), .switchTo("My Mac"))
    XCTAssertEqual(VoiceRouter.route("use the agent for code", c), .switchTo("Coding agent"))
    XCTAssertEqual(VoiceRouter.route("what's this plant?", c), .look("what's this plant?"))
    XCTAssertEqual(VoiceRouter.route("look at this", c), .look(nil))
    XCTAssertEqual(VoiceRouter.route("what's the tallest building in Ohio?", c), .ask("what's the tallest building in Ohio?"))
    XCTAssertEqual(VoiceRouter.route("add milk to my shopping list", c), .ask("add milk to my shopping list"))
  }

  func testAssistantAndDrafts() {
    var c = VoiceContext()
    XCTAssertEqual(VoiceRouter.route("take notes", c), .assistant(about: nil))
    XCTAssertEqual(VoiceRouter.route("work with me on the Fall launch", c), .assistant(about: "the Fall launch"))
    XCTAssertEqual(VoiceRouter.route("let's create a presentation about the Fall launch", c), .make(.slides, "let's create a presentation about the Fall launch"))
    c.assistantOn = true
    XCTAssertEqual(VoiceRouter.route("wrap up and put it in a doc", c), .wrapUp(.document))
    XCTAssertEqual(VoiceRouter.route("send this to an agent", c), .wrapUp(.agent))
    XCTAssertEqual(VoiceRouter.route("wrap it up", c), .wrapUp(nil))
    XCTAssertEqual(VoiceRouter.route("capture this", c), .capture)
    XCTAssertEqual(VoiceRouter.route("what should I say?", c), .nudge)
    XCTAssertEqual(VoiceRouter.route("when did we say we'd ship?", c), .ask("when did we say we'd ship?"))
    c.draftOpen = true
    XCTAssertEqual(VoiceRouter.route("make slide 3 shorter", c), .followUp("make slide 3 shorter"))
  }
}

final class MemoryTests: XCTestCase {
  func testMergesLinksRecallsAndForgets() throws {
    var g = MemoryGraph()
    g.merge(MemoryDelta(
      entries: [.init(kind: .project, name: "Fall launch", note: "Beta in testing"), .init(kind: .person, name: "Priya", note: "Runs events"),
                .init(kind: .fact, name: "Parking", note: "Garage code is on the fridge")],
      ties: [.init(from: "Priya", to: "fall launch", label: "works on"), .init(from: "Priya", to: "Nobody", label: "knows")]))
    g.merge(MemoryDelta(entries: [.init(kind: .project, name: "fall Launch", note: "Ships October 14")]))
    XCTAssertEqual(g.nodes.count, 3, "the same project isn't added twice")
    XCTAssertEqual(g.links.count, 1)

    let c = try XCTUnwrap(g.context(for: "When does the Fall launch ship?"))
    XCTAssertTrue(c.contains("Ships October 14"))
    XCTAssertTrue(c.contains("Priya"), "linked entries come along")
    XCTAssertFalse(c.contains("Garage"), "unrelated memories stay on the phone")
    XCTAssertNil(g.context(for: "What's the weather?"))

    XCTAssertEqual(try JSONDecoder().decode(MemoryGraph.self, from: JSONEncoder().encode(g)), g)
    g.forget(try XCTUnwrap(g.nodes.first { $0.name == "Priya" }).id)
    XCTAssertTrue(g.links.isEmpty)
  }
}

final class AssistantTests: XCTestCase {
  func testKeepsABoardThenWritesNotesAndMemory() async throws {
    var memory = MemoryGraph()
    memory.merge(MemoryDelta(entries: [.init(kind: .project, name: "Fall launch", note: "Beta in testing")]))
    let a = AssistantEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), about: "the Fall launch", memory: memory, pause: 0.1)
    await a.hear("Priya can you book the venue", toClaude: false)
    await a.hear("remember Sam owns testing", toClaude: true)
    var board: AssistantBoard?
    for await u in a.updates { if case .board(let b) = u { board = b; break } }
    XCTAssertEqual(board?.todos, [.init(text: "Book the venue", owner: "Priya")])
    XCTAssertEqual(board?.suggestion, "Who owns pricing?")
    let known = await a.context()
    XCTAssertTrue(known.contains("Ship October 14") && known.contains("[to you] remember Sam"))

    let done = try await a.finish()
    XCTAssertEqual(done.memory.ties, [.init(from: "Priya", to: "Fall launch", label: "works on")])
    let after = await a.context()
    XCTAssertFalse(after.contains("remember Sam"), "the transcript is gone once the notes are written")

    let reqs = try await FakeAPI.requests().filter { $0["body"]?["output_config"]?["format"] != nil }
    let sent = String(decoding: try XCTUnwrap(reqs.first).encoded(), as: UTF8.self)
    XCTAssertTrue(sent.contains("Beta in testing"), "memory goes along when it's relevant")
    XCTAssertTrue(sent.contains("[to you] remember Sam"))
  }

  func testAnOutageLosesNothing() async throws {
    let a = AssistantEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: URL(string: "http://127.0.0.1:9")!), about: nil, memory: MemoryGraph(), pause: 0.05)
    await a.hear("Ship on the fourteenth", toClaude: false)
    for await u in a.updates { if case .behind = u { break } }
    do { _ = try await a.finish(); XCTFail("should have thrown") } catch {}
    let kept = await a.context()
    XCTAssertTrue(kept.contains("Ship on the fourteenth"), "still here to try again")
    await a.discard()
  }
}

final class ConnectedAgentTests: XCTestCase {
  func testFindsYourAgentsAndTheirQuestionsReachYou() async throws {
    let config = ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url())
    let dir = AccountDirectory(config: config)
    let agents = try await dir.agents()
    XCTAssertEqual(agents.map(\.name), ["Research"], "archived agents are left out")
    let match = AccountDirectory.bestMatch(for: agents[0], environments: try await dir.environments(), vaults: try await dir.vaults())
    XCTAssertEqual(match.environment, "env_research")
    XCTAssertEqual(match.vaults, ["vlt_research"])

    let mine = ConnectedAgent(id: agents[0].id, name: "Research", environmentId: match.environment!, vaultIds: match.vaults)
    let engine = AgentEngine(config: config, settings: AgentSettings(deleteWhenDismissed: false), setup: nil, saveSetup: { _ in })
    let run = try await engine.start("compare bags, and ask me", with: mine)
    XCTAssertEqual(run.title, "Research: Compare bags, and ask me")
    var feed = Feed()
    var skipped = false
    for await e in run.events {
      feed.apply(e)
      if case .note(let n) = e, n.contains("send_invoice") { skipped = true }
      if case .question(let q) = e {
        XCTAssertEqual(q.options, ["Red", "Blue"])
        XCTAssertTrue(feed.needsYou)
        await run.answer(q.id, with: "Blue")
      }
      if case .done = e { break }
    }
    XCTAssertTrue(skipped, "a tool meant for another app doesn't hang the run")
    XCTAssertTrue(feed.text.contains("Picked Blue."))
    XCTAssertFalse(feed.needsYou)
    let reqs = try await FakeAPI.requests()
    let made = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/sessions" })
    XCTAssertEqual(made["body"]?["agent"]?.string, "agent_research")
    XCTAssertEqual(made["body"]?["vault_ids"]?[0]?.string, "vlt_research")
  }

  func testDestinationsMigrateAndSwitch() throws {
    let old = #"{"enabled":true,"backend":"server","repos":[],"serverURL":"https://mac.example.ts.net","pullRequests":true}"#
    var c = try JSONDecoder().decode(CodeSettings.self, from: Data(old.utf8))
    XCTAssertEqual(c.active?.id, CodeTarget.firstId)
    XCTAssertEqual(c.active?.serverURL, "https://mac.example.ts.net")
    let agent = CodeTarget(name: "Coding agent", backend: .agent, repos: ["a/b"])
    c.save(agent)
    XCTAssertEqual(c.active?.name, "My Mac", "adding one doesn't switch")
    c.activeId = agent.id
    XCTAssertEqual(try JSONDecoder().decode(CodeSettings.self, from: JSONEncoder().encode(c)), c)
    c.remove(agent.id)
    XCTAssertEqual(c.active?.name, "My Mac")
    XCTAssertTrue(try JSONDecoder().decode(CodeSettings.self, from: Data(#"{"enabled":false,"backend":"agent"}"#.utf8)).targets.isEmpty)
  }

  func testPairingLinks() throws {
    let ok = try XCTUnwrap(PairingLink(URL(string: "claudeglasses://pair?url=https%3A%2F%2Fmac.tail1.ts.net&token=0123456789abcdef0123&name=Studio")!))
    XCTAssertEqual([ok.url, ok.name, ok.host], ["https://mac.tail1.ts.net", "Studio", "mac.tail1.ts.net"])
    for bad in ["claudeglasses://pair?url=http%3A%2F%2Fmac.example&token=0123456789abcdef0123", "claudeglasses://pair?url=https%3A%2F%2Fmac.example&token=x", "claudeglasses://other"] {
      XCTAssertNil(PairingLink(URL(string: bad)!), bad)
    }
  }
}
