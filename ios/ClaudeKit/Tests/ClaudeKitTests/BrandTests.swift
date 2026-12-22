import XCTest

@testable import ClaudeKit

final class BrandTests: XCTestCase {
  func testItOnlyAsksWhenItCantTell() {
    let b = Brand.salesforce
    for said in ["make a work deck about Q3", "a Salesforce-themed deck", "slides for the sales force kickoff", "make a flyer for work", "turn this into a work one-pager"] {
      XCTAssertEqual(b.isWork(said), true, said)
    }
    for said in ["a personal deck about Italy", "slides, not for work", "a deck, it's not a work deck", "a flyer for fun"] { XCTAssertEqual(b.isWork(said), false, said) }
    for said in ["turn these ideas into a slide deck", "a deck about how photosynthesis works", "a flyer for Saturday's planting day"] { XCTAssertNil(b.isWork(said), said) }
  }

  func testTheBrandTravelsInsideTheDesignSkill() throws {
    let kit = BrandKit(.salesforce, logo: Data([1]), template: Data([2]), isPotx: true)
    let files = Dictionary(uniqueKeysWithValues: Studio.files(kit).map { ($0.path, $0.data) })
    XCTAssertEqual(files["glasses-studio/brand/logo.png"], Data([1]))
    XCTAssertEqual(files["glasses-studio/brand/template.potx"], Data([2]))
    let json = try JSON.parse(String(decoding: try XCTUnwrap(files["glasses-studio/brand/brand.json"]), as: UTF8.self))
    XCTAssertEqual(json["theme"]?["accent"]?.string, "0176D3")
    XCTAssertFalse(Studio.files().contains { $0.path.contains("brand/") })
    XCTAssertNotEqual(kit.print, BrandKit(.salesforce, logo: Data([1])).print)
  }

  func testWorkAndPersonalPrompts() throws {
    for mac in [true, false] {
      XCTAssertTrue(makePrompt(.slides, request: "a deck", notes: nil, inCowork: mac, brand: .salesforce).contains("Salesforce"))
      XCTAssertTrue(makePrompt(.slides, request: "a deck", notes: nil, inCowork: mac, personal: true).contains("personal, not for work"))
      XCTAssertFalse(makePrompt(.slides, request: "a deck", notes: nil, inCowork: mac).contains("for work"))
    }
    XCTAssertTrue(try XCTUnwrap(makeRubric(.slides, brand: .salesforce)).contains("Salesforce brand"))
  }

  func testCompanyFilesOnlyGoWithWork() async throws {
    let saved = LockedBox<AgentSetup?>(nil)
    let mine = AgentSetup(agentId: "agent_mine", environmentId: "env_mine", webAccess: true, model: ClaudeConfig(apiKey: "").workModel, studioId: "skill_plain")
    let e = AgentEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), settings: AgentSettings(deleteWhenDismissed: false), setup: mine,
                        brand: BrandKit(.salesforce, template: Data("PK".utf8)), saveSetup: { saved.value = $0 })
    func lastAgent() async throws -> JSON {
      let all = try await FakeAPI.requests()
      return try XCTUnwrap(all.last { $0["path"]?.string == "/v1/sessions" }?["body"]?["agent"])
    }

    await (try await e.make("a flyer for the garden club", rubric: "r", work: false)).dismiss()
    let personal = try await lastAgent()
    XCTAssertEqual(personal.string, "agent_mine", "the agent as it is, which has no company files")
    XCTAssertNil(saved.value?.brandId)

    await (try await e.make("the quarterly deck", rubric: "r", work: true)).dismiss()
    let work = try await lastAgent()
    XCTAssertEqual(work["type"]?.string, "agent_with_overrides")
    XCTAssertEqual(work["skills"]?.array?.compactMap { $0["skill_id"]?.string }, ["skill_studio", "pptx", "docx", "xlsx", "pdf"])
    XCTAssertEqual(saved.value?.brandId, "skill_studio")
    XCTAssertEqual(saved.value?.studioId, "skill_plain")
    let sent = try await FakeAPI.requests().last { $0["path"]?.string == "/v1/skills" }?["body"]?["files"]?.array?.compactMap(\.string) ?? []
    XCTAssertTrue(sent.contains("glasses-studio/brand/template.pptx"))
  }

  func testTheAnswerStartsTheWork() async throws {
    let answers = LockedBox<[String]>([])
    let run = AskFirstRun(title: "Q3", ask: "Is this for work or personal?", options: ["Work", "Personal"]) { a in
      answers.value.append(a)
      return (try await DemoAgents(speed: 200, autoApprove: true).start("a deck", with: nil), "Your Mac is asleep, so an agent is making this")
    }
    var feed = Feed()
    var note: String?
    for await e in run.events {
      feed.apply(e)
      if case .question(let q) = e {
        XCTAssertEqual(feed.question?.options, ["Work", "Personal"])
        await run.answer(q.id, with: "Work")
        await run.answer(q.id, with: "Personal")
      }
      if case .note(let n) = e, note == nil { note = n }
      if case .done = e { break }
    }
    XCTAssertEqual(answers.value, ["Work"], "a second tap doesn't start it twice")
    XCTAssertNil(feed.question)
    XCTAssertEqual(note, "Your Mac is asleep, so an agent is making this")
    await run.dismiss()
  }

  func testStoppingBeforeAnsweringStartsNothing() async throws {
    let started = LockedBox(false)
    let run = AskFirstRun(title: "Q3", ask: "?", options: ["Work"]) { _ in
      started.value = true
      return (try await DemoAgents().start("x", with: nil), nil)
    }
    await run.interrupt()
    await run.answer("first", with: "Work")
    XCTAssertFalse(started.value)
    await run.dismiss()
  }
}
