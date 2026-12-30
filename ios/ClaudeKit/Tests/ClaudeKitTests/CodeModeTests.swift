import Foundation
import XCTest

@testable import ClaudeKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Starts code-server/ in demo mode (a scripted Claude Code) once for all tests.
enum CodeServer {
  nonisolated(unsafe) static var process: Process?
  nonisolated(unsafe) static var cached: URL?
  static let token = "code-test-token-1234567890"
  /// The one project it has, in a code folder of its own, so it's the same on every machine.
  static let project = "photo-book"

  static func url() throws -> URL {
    if let u = cached { return u }
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
    let dir = repo.appendingPathComponent("code-server")
    let tsx = dir.appendingPathComponent("node_modules/.bin/tsx")
    guard FileManager.default.fileExists(atPath: tsx.path) else { throw XCTSkip("Run `npm install` in code-server/") }
    let port = Int.random(in: 20000...40000)
    let code = FileManager.default.temporaryDirectory.appendingPathComponent("claudekit-code-\(port)")
    try FileManager.default.createDirectory(at: code.appendingPathComponent(project), withIntermediateDirectories: true)
    let p = Process()
    p.executableURL = tsx
    p.arguments = ["src/server.ts"]
    p.currentDirectoryURL = dir
    var env = ProcessInfo.processInfo.environment
    env["CODE_SERVER_MOCK"] = "1"
    env["MOCK_SPEED"] = "0.05"
    env["CODE_SERVER_TOKEN"] = token
    env["PORT"] = String(port)
    env["EXIT_WITH_PARENT"] = "1"
    env["CODE_ROOTS"] = code.path
    env["PROJECT_NAMES"] = code.appendingPathComponent("names.json").path
    p.environment = env
    let out = Pipe()
    p.standardOutput = out
    p.standardInput = Pipe()
    p.standardError = FileHandle.nullDevice
    try p.run()
    process = p
    _ = out.fileHandleForReading.readData(ofLength: 10)
    // waited for the "listening" line
    let u = URL(string: "http://127.0.0.1:\(port)")!
    cached = u
    return u
  }
}

final class CodeModeTests: XCTestCase {
  func testPickProject() {
    let repos = ["ckaragitz/family-photos", "ckaragitz/claude-for-glasses"]
    XCTAssertEqual(pickProject("fix the intro in claude for glasses", from: repos), "ckaragitz/claude-for-glasses")
    XCTAssertEqual(pickProject("speed up family-photos uploads", from: repos), "ckaragitz/family-photos")
    XCTAssertEqual(pickProject("refactor something", from: repos), "ckaragitz/family-photos")
    XCTAssertEqual(pickProject("x", from: repos, explicit: "claude-for-glasses"), "ckaragitz/claude-for-glasses")
    XCTAssertEqual(pickProject("x", from: repos, explicit: "FamilyPhotos"), "ckaragitz/family-photos")
    XCTAssertEqual(pickProject("x", from: ["sam/familyphotos", "sam/family-photos"], explicit: "family-photos"), "sam/family-photos")
    // Never into another project than the one they said.
    XCTAssertNil(pickProject("fix the intro in claude for glasses", from: repos, explicit: "shop-api"))
    XCTAssertNil(pickProject("x", from: repos, explicit: "someone-else/family-photos"))
    XCTAssertNil(pickProject("x", from: ["sam/claude-tools"], explicit: "cloud-tools"))
    XCTAssertNil(pickProject("x", from: ["sam/日記"], explicit: "写真"))
    XCTAssertNil(pickProject("x", from: ["sam/_"], explicit: "-"))
    XCTAssertEqual(pickProject("x", from: ["sam/日記", "sam/写真"], explicit: "写真"), "sam/写真")
    XCTAssertNil(pickProject("x", from: []))
  }

  func testCodingAgentMountsTheRepoAndKeepsTokensOutOfTheSandbox() async throws {
    let saved = LockedBox<CodeSetup?>(nil)
    let engine = CodeAgentEngine(
      config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()),
      settings: AgentSettings(autoApprove: true, deleteWhenDismissed: false),
      code: CodeTarget(name: "Coding agent", backend: .agent, repos: ["ckaragitz/family-photos", "ckaragitz/claude-for-glasses"]),
      githubToken: "ghp_test", setup: nil, saveSetup: { saved.value = $0 })
    let run = try await engine.start("make the intro smoother in claude-for-glasses", project: nil)
    XCTAssertTrue(run.title.hasPrefix("claude-for-glasses: "))
    for await e in run.events { if case .done = e { break } }
    await run.dismiss()
    XCTAssertEqual(saved.value?.vaultId, "vlt_fake")
    XCTAssertNotEqual(saved.value?.tokenPrint, "ghp_test")

    let reqs = try await FakeAPI.requests()
    let agent = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/agents" })
    XCTAssertEqual(agent["body"]?["name"]?.string, "Glasses Developer")
    XCTAssertEqual(agent["body"]?["mcp_servers"]?[0]?["url"]?.string, githubMCPURL)
    XCTAssertEqual(agent["body"]?["tools"]?[1]?["name"]?.string, "ask_wearer")
    XCTAssertEqual(agent["body"]?["tools"]?[2]?["type"]?.string, "mcp_toolset")
    let env = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/environments" && $0["method"]?.string == "POST" })
    XCTAssertEqual(env["body"]?["config"]?["networking"]?["type"]?.string, "unrestricted")
    let cred = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/vaults/vlt_fake/credentials" })
    XCTAssertEqual(cred["body"]?["auth"]?["type"]?.string, "static_bearer")
    XCTAssertEqual(cred["body"]?["auth"]?["mcp_server_url"]?.string, githubMCPURL)
    let session = try XCTUnwrap(reqs.last { $0["path"]?.string == "/v1/sessions" && $0["method"]?.string == "POST" })
    let repo = try XCTUnwrap(session["body"]?["resources"]?[0])
    XCTAssertEqual(repo["type"]?.string, "github_repository")
    XCTAssertEqual(repo["url"]?.string, "https://github.com/ckaragitz/claude-for-glasses")
    XCTAssertEqual(repo["mount_path"]?.string, "/workspace/claude-for-glasses")
    XCTAssertEqual(session["body"]?["vault_ids"]?[0]?.string, "vlt_fake")
    let message = try XCTUnwrap(reqs.last { $0["body"]?["events"]?[0]?["type"]?.string == "user.message" })
    let text = message["body"]?["events"]?[0]?["content"]?[0]?["text"]?.string ?? ""
    XCTAssertTrue(text.hasPrefix("Repository: ckaragitz/claude-for-glasses"))
    XCTAssertFalse(text.contains("ghp_test"), "the GitHub token never goes into the conversation")
  }

  func testACloudJobSaysSoWhenATaskDidntGetThere() async throws {
    let engine = CodeAgentEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:9"))), settings: AgentSettings(),
                                 code: CodeTarget(name: "x", backend: .agent), githubToken: "ghp_test", setup: nil, saveSetup: { _ in })
    let run = try XCTUnwrap(engine.reopen(PastRun(id: "kept", sessionId: "sesn_past", title: "x", finished: true)))
    do {
      try await run.tell("make it blue too")
      XCTFail("nobody was there")
    } catch {}
    // Sent the usual way, the job itself shows it.
    Task { await run.send("make it blue too") }
    for await e in run.events { if case .error = e { return } }
    XCTFail("it never said so")
  }

  func testCodingAgentNeedsARepo() async throws {
    let engine = CodeAgentEngine(
      config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), settings: AgentSettings(),
      code: CodeTarget(name: "x", backend: .agent), githubToken: "ghp_test", setup: nil, saveSetup: { _ in })
    do {
      _ = try await engine.start("anything", project: nil)
      XCTFail("expected an error")
    } catch let e as CodeModeError {
      XCTAssertTrue(e.description.contains("Add a GitHub repo"))
    }
  }

  func testClaudeCodeServerRunAsksThenReports() async throws {
    let client = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))
    let engine = CodeServerEngine(client: client, autoApprove: false)
    let run = try await engine.start("fix the date bug", project: nil)
    var feed = Feed()
    var asked = false
    for await e in run.events {
      feed.apply(e)
      if case .approval(let a) = e {
        asked = true
        XCTAssertEqual(a.action, "Run a command")
        XCTAssertEqual(a.code, "npm test")
        await run.decide(a.id, allow: true)
      }
      if case .done = e { break }
    }
    XCTAssertTrue(asked)
    XCTAssertTrue(feed.text.contains("Fixed it"))
    XCTAssertTrue(feed.steps.contains { $0.label == "Editing a file" && $0.status == .done })
    await run.dismiss()
  }

  /// Without this, a yes that got lost on the way would leave the job waiting, and nothing would say so.
  func testItAsksAgainWhenAnAnswerDidntGetThere() async throws {
    // Nobody answers there.
    let run = CodeServerRun(client: try XCTUnwrap(CodeServerClient(url: "http://127.0.0.1:9", token: CodeServer.token)), id: "a", title: "Date", autoApprove: false)
    let ask = Approval(id: "p1", tool: "Bash", summary: "npm test", action: "Run a command", code: "npm test"), question = Question(id: "q1", text: "Which one?", options: ["A", "B"])
    run.pass(.approval(ask))
    run.pass(.question(question))
    await run.decide("p1", allow: true)
    await run.answer("q1", with: "A")
    // Settled at the computer in the meantime, so there's nothing left to ask.
    run.pass(.resolved(id: "p1", label: "Allowed"))
    await run.decide("p1", allow: true)
    run.pass(.done(stopReason: "end_turn", elapsedMs: 0))
    var asked: [String] = [], notes = 0
    for await e in run.events {
      switch e {
      case .approval(let a): asked.append(a.id)
      case .question(let q): asked.append(q.id)
      case .note: notes += 1
      default: break
      }
      if case .done = e { break }
    }
    XCTAssertEqual(asked, ["p1", "q1", "p1", "q1"])
    XCTAssertEqual(notes, 3)
  }

  func testAJobGoesOnWhenItsComputerGetsAnotherAddress() async throws {
    let here = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))
    let started = try await CodeServerEngine(client: here, autoApprove: false).start("fix the date bug", project: nil), id = await started.sessionId()
    // Nobody answers at the old one.
    let old = try XCTUnwrap(CodeServerClient(url: "http://127.0.0.1:9", token: CodeServer.token))
    let run = try XCTUnwrap(CodeServerEngine(client: old, autoApprove: false).reopen(PastRun(id: "a", sessionId: try XCTUnwrap(id), title: "Date", finished: false, started: Date(), spent: 0, files: [])))
    XCTAssertEqual(computer(of: run), old.identity)
    XCTAssertTrue(isOn(run, CodeTarget(name: "Mac", backend: .server, serverURL: "http://127.0.0.1:9"), old))
    XCTAssertFalse(isOn(run, CodeTarget(name: "Mac", backend: .server, serverURL: here.baseURL.absoluteString), here))
    try await Task.sleep(for: .milliseconds(300))
    move(run, to: here)
    XCTAssertEqual(computer(of: run), here.identity)
    var feed = Feed()
    for await e in run.events {
      feed.apply(e)
      if case .approval(let a) = e { await run.decide(a.id, allow: true) }
      if case .done = e { break }
    }
    XCTAssertTrue(feed.text.contains("Fixed it"))
    await run.dismiss()
  }

  func testTheSameComputerOnItsOtherPort() {
    let mac = CodeTarget(name: "Mac", backend: .server, serverURL: "https://mac.example.ts.net")
    for same in ["https://mac.example.ts.net", "https://mac.example.ts.net:8443", "https://mac.example.ts.net:443/"] { XCTAssertTrue(mac.isAt(same), same) }
    for other in ["https://other.example.ts.net:8443", "http://mac.example.ts.net:8443", "https://mac.example.ts.net:9000", "https://me@mac.example.ts.net:8443", "https://mac.example.ts.net/else", ""] { XCTAssertFalse(mac.isAt(other), other) }
    XCTAssertTrue(CodeTarget(name: "Mac", backend: .server, serverURL: "https://mac.example.ts.net:8443").isAt("https://mac.example.ts.net"))
    XCTAssertTrue(CodeTarget(name: "Here", backend: .server, serverURL: "http://localhost:8787").isAt("http://localhost:8787"))
    let typed = CodeTarget(name: "Mac", backend: .server, serverURL: "mac.example.ts.net ")
    for same in ["https://mac.example.ts.net", "https://mac.example.ts.net:8443"] { XCTAssertTrue(typed.isAt(same), "typed without https: \(same)") }
    XCTAssertFalse(CodeTarget(name: "Mac", backend: .server).isAt(""))
  }

  func testClaudeCodeServerLogsAReportOnce() async throws {
    let client = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))
    var r = FeedbackReport(.bug, said: "the timer doesn't ring", scene: FeedbackScene(screen: "Home", setup: "App 1.0 (1)"))
    r.wrote(FeedbackText(title: "The timer doesn't ring", parts: [.init("What happened", "It ran out & nothing rang."), .init("Where", FeedbackWriter.whereItWas(r, .bug))]), for: r.turn)
    let first = try await client.log(r), again = try await client.log(r)
    XCTAssertEqual(first, again)
    XCTAssertEqual(first.link, "https://github.com/\(FeedbackPost.repo)/issues/\(try XCTUnwrap(first.number))")
  }

  func testClaudeCodeServerListsAndPicksUpKeyboardSessions() async throws {
    let client = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))
    let engine = CodeServerEngine(client: client, autoApprove: true)
    let sessions = try await engine.sessions()
    let keyboard = try XCTUnwrap(sessions.first { $0.origin == .keyboard })
    XCTAssertEqual(keyboard.title, "Add motion to the glasses app")
    XCTAssertEqual(keyboard.project, "claude-for-glasses")
    let run = try await engine.resume(keyboard, with: "could you look into the flicker?")
    var labels: [String] = []
    for await e in run.events {
      if case .phase(_, let l) = e { labels.append(l) }
      if case .done = e { break }
    }
    XCTAssertTrue(labels.contains("Picking up where you left off"))
  }

  func testWrongPairingTokenIsExplained() async throws {
    let client = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: "wrong-token-000000000000"))
    do {
      _ = try await CodeServerEngine(client: client, autoApprove: false).sessions()
      XCTFail("expected an error")
    } catch let e as CodeModeError {
      XCTAssertTrue(e.description.contains("pairing token"))
    }
  }

  func testDemoCodeOpensAPullRequest() async throws {
    let run = try await DemoCode(speed: 50).start("fix the intro stutter in claude-for-glasses", project: nil)
    var feed = Feed()
    for await e in run.events {
      feed.apply(e)
      if case .approval(let a) = e { await run.decide(a.id, allow: true) }
      if case .done = e { break }
    }
    XCTAssertTrue(feed.text.contains("PR #42"))
    XCTAssertTrue(feed.steps.contains { $0.label == "Opening a pull request" })
  }

  func testAlertsDeskAndCloudWork() async throws {
    let client = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))
    let engine = CodeServerEngine(client: client, autoApprove: false)
    // Something that needs an OK shows up without following that session.
    let run = try await engine.start("tidy up the readme", project: nil)
    var alert: Attention?
    for await a in client.alerts() { if case .needsYou(let x) = a, x.sessionId == run.id, x.kind == .approval { alert = x; break } }
    let request = try XCTUnwrap(alert?.requestId)
    XCTAssertEqual(alert?.headline, "Claude needs your OK")
    // A notification can answer it with nothing else open.
    let follower = try await engine.follow(run.id, title: "x")
    await follower.decide(request, allow: true)
    for await a in client.alerts() { if case .needsYou(let x) = a, x.sessionId == run.id, x.kind == .finished { break } }

    // The app was opened again since: what it did is all there.
    let back = try XCTUnwrap(engine.reopen(PastRun(id: "kept", sessionId: run.id, title: "x", finished: false)))
    var again = Feed()
    for await e in back.events { again.apply(e); if case .done = e { break } }
    XCTAssertFalse(again.text.isEmpty)
    XCTAssertFalse(again.steps.isEmpty)

    let desk = try await engine.start("ask me about the deck", at: .cowork)
    for await e in desk.events {
      if case .question(let q) = e { await desk.answer(q.id, with: q.options.first ?? "ok") }
      if case .approval(let a) = e { await desk.decide(a.id, allow: true) }
      if case .done = e { break }
    }
  }
}
