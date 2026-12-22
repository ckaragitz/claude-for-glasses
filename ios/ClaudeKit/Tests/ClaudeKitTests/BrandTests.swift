import XCTest

@testable import ClaudeKit

final class BrandTests: XCTestCase {
  private let salesforce = Brand.salesforce
  private let acme = Brand(id: "a", name: "Acme", accent: "FF0000", dark: "200000")
  private let labs = Brand(id: "l", name: "Acme Labs", accent: "00FF00", dark: "002000")
  private let ben = Brand(id: "b", name: "Ben & Jerry's", accent: "0000FF", dark: "000020")
  private let garden = Brand(id: "g", name: "Garden Club", accent: "2F855A", dark: "12291E")
  private var all: [Brand] { [salesforce, acme, labs, ben, garden] }

  func testOneWorkBrandOnlyAsksWhenItCantTell() {
    let b = [salesforce]
    for said in ["make a work deck about Q3", "a Salesforce-themed deck", "slides for the sales force kickoff", "make a flyer for work", "turn this into a work one-pager"] {
      XCTAssertEqual(BrandChoice(said, from: b), .use(salesforce), said)
    }
    for said in ["a personal deck about Italy", "slides, not for work", "a deck, it's not a work deck", "a flyer for fun", "a deck, not for Salesforce"] { XCTAssertEqual(BrandChoice(said, from: b), .none, said) }
    for said in ["turn these ideas into a slide deck", "a deck about how photosynthesis works", "a flyer for Saturday's planting day"] { XCTAssertEqual(BrandChoice(said, from: b), .unclear, said) }
    XCTAssertEqual(BrandChoice.question(for: b).options, ["Work", "Personal"])
  }

  func testAKitIsPickedByName() {
    for (said, brand) in [("make a deck for Acme", acme), ("Acme's quarterly deck", acme), ("a deck for Acme Labs", labs), ("a flyer for ben and jerry's", ben), ("a flyer for Ben & Jerry\u{2019}s", ben),
                          ("a flyer for the garden club, not for work", garden), ("a work deck", salesforce), ("a deck for Acme, not Acme Labs", acme), ("a sales force deck", salesforce)] {
      XCTAssertEqual(BrandChoice(said, from: all), .use(brand), said)
    }
    for said in ["a deck comparing Acme and Salesforce", "a deck about gardens", "a deck, not for Acme", "a placement deck"] { XCTAssertEqual(BrandChoice(said, from: all), .unclear, said) }
    for said in ["a deck with no brand", "a personal deck about Acme", "a flyer without a logo", "slides, not for work"] { XCTAssertEqual(BrandChoice(said, from: all), .none, said) }
    XCTAssertEqual(BrandChoice("a work deck", from: [acme, garden]), .unclear, "nothing here is work, so it asks")
    XCTAssertEqual(BrandChoice("a deck", from: []), .unclear)
  }

  func testTheQuestionFitsTheGlassesAndUnderstandsTheAnswer() {
    XCTAssertEqual(BrandChoice.question(for: all).options, ["Salesforce", "Acme", "Acme Labs", "No brand", "Ben & Jerry's", "Garden Club"])
    XCTAssertEqual(BrandChoice.question(for: [acme]).options, ["Acme", "No brand"])
    for (said, brand) in [("Acme", acme), ("the garden club one", garden), ("Work", salesforce), ("it's for work", salesforce), ("ben and jerrys", ben)] {
      XCTAssertEqual(BrandChoice.answer(said, from: all).brand, brand, said)
    }
    for said in ["No brand", "Personal", "for school", "not for work"] { XCTAssertNil(BrandChoice.answer(said, from: all).brand, said) }
    XCTAssertNil(BrandChoice.answer("No brand", from: all).also)
    XCTAssertEqual(BrandChoice.answer("for school", from: all).also, "for school")
  }

  func testNamesHaveToBeSayable() {
    XCTAssertNil(Brand.problem(withName: "Globex", others: all))
    for n in ["acme", " ", "!!", "Work", "no brand"] { XCTAssertNotNil(Brand.problem(withName: n, others: all), n) }
  }

  func testTheOneBrandFromBeforeCarriesOver() throws {
    let b = try JSONDecoder().decode(Brand.self, from: Data(#"{"name":"Acme","accent":"FF0000","dark":"200000","more":{}}"#.utf8))
    XCTAssertEqual(b.id, Brand.firstId)
    XCTAssertTrue(b.isWork)
    let old = #"{"agentId":"a","environmentId":"e","webAccess":true,"model":"m","revision":7,"studioId":"s","brandId":"skill_b","brandPrint":"p"}"#
    let s = try JSONDecoder().decode(AgentSetup.self, from: Data(old.utf8))
    XCTAssertEqual(s.brandSkills[Brand.firstId]?.skillId, "skill_b")
    XCTAssertFalse(s.oldStudioHasBrand)
    XCTAssertEqual(try JSONDecoder().decode(AgentSetup.self, from: JSONEncoder().encode(s)), s)
    XCTAssertTrue(try JSONDecoder().decode(AgentSetup.self, from: Data(old.replacingOccurrences(of: #""brandId":"skill_b","#, with: "").utf8)).oldStudioHasBrand)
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
      XCTAssertFalse(makePrompt(.slides, request: "a deck", notes: nil, inCowork: mac).contains("This is"))
    }
    XCTAssertTrue(try XCTUnwrap(makeRubric(.slides, brand: .salesforce)).contains("Salesforce brand"))
  }

  func testCompanyFilesOnlyGoWithWork() async throws {
    let saved = LockedBox<AgentSetup?>(nil)
    let mine = AgentSetup(agentId: "agent_mine", environmentId: "env_mine", webAccess: true, model: ClaudeConfig(apiKey: "").workModel, studioId: "skill_plain")
    let e = AgentEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), settings: AgentSettings(deleteWhenDismissed: false), setup: mine,
                        brandKit: { id in id == "salesforce" ? BrandKit(.salesforce, template: Data("PK".utf8)) : id == "a" ? BrandKit(Brand(id: "a", name: "Acme", accent: "FF0000", dark: "200000")) : nil }, saveSetup: { saved.value = $0 })
    func lastAgent() async throws -> JSON {
      let all = try await FakeAPI.requests()
      return try XCTUnwrap(all.last { $0["path"]?.string == "/v1/sessions" }?["body"]?["agent"])
    }

    await (try await e.make("a flyer for the garden club", rubric: "r", brand: nil)).dismiss()
    let personal = try await lastAgent()
    XCTAssertEqual(personal.string, "agent_mine", "the agent as it is, which has no company files")
    XCTAssertEqual(saved.value?.brandSkills ?? [:], [:])

    await (try await e.make("the quarterly deck", rubric: "r", brand: "salesforce")).dismiss()
    let work = try await lastAgent()
    XCTAssertEqual(work["type"]?.string, "agent_with_overrides")
    XCTAssertEqual(work["skills"]?.array?.compactMap { $0["skill_id"]?.string }, ["skill_studio", "pptx", "docx", "xlsx", "pdf"])
    XCTAssertEqual(saved.value?.brandSkills["salesforce"]?.skillId, "skill_studio")
    XCTAssertEqual(saved.value?.studioId, "skill_plain")
    let sent = try await FakeAPI.requests().last { $0["path"]?.string == "/v1/skills" }?["body"]?["files"]?.array?.compactMap(\.string) ?? []
    XCTAssertTrue(sent.contains("glasses-studio/brand/template.pptx"))

    await (try await e.make("the pitch", rubric: "r", brand: "a")).dismiss()
    XCTAssertEqual(Set(try XCTUnwrap(saved.value).brandSkills.keys), ["salesforce", "a"], "each kit has its own skill")
    let acme = try await FakeAPI.requests().last { $0["path"]?.string == "/v1/skills" }?["body"]?["files"]?.array?.compactMap(\.string) ?? []
    XCTAssertFalse(acme.contains { $0.contains("template") }, "one kit's files never go with another's")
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
