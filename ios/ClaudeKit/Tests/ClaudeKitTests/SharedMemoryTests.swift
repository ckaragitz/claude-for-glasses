import XCTest
@testable import ClaudeKit

/// Bringing in what Claude knows elsewhere, and sharing it with a computer. Everyone in here is made up.
final class SharedMemoryTests: XCTestCase {
  private func read(_ s: String) -> [String] {
    MemoryText.read(s).map { "\($0.kind.rawValue)|\($0.name)|\($0.note)" }
  }

  func testReadsTheAnswerItAsksFor() {
    XCTAssertEqual(read("""
      Here's everything I remember about you:

      ```
      ## People
      - Ana Ruiz: your sister, a vet
      - **Bo** (neighbor): waters the plants
      ## Projects
      - Treehouse: started in May, the roof is next
      ## Decisions
      - Car: keeping the old one until spring
      ## To-dos
      - Call the plumber
      - [x] Paint the fence
      ## Good to know
      - Coffee: likes it black
      - Gets up at 6:30 on weekdays
      ```

      Let me know if you want more detail.
      """), [
        "person|Ana Ruiz|your sister, a vet", "person|Bo|neighbor; waters the plants", "project|Treehouse|started in May, the roof is next",
        "decision|Car|keeping the old one until spring", "todo||Call the plumber", "fact|Coffee|likes it black", "fact||Gets up at 6:30 on weekdays",
      ])
  }

  func testReadsMemoryFilesAndPlainLists() {
    // One of the files in Claude's own export.
    XCTAssertEqual(read("""
      ---
      name: home-network
      description: Router and cabling at home
      ---
      # Home network
      - [2026-03-02] - The router is in the hall
      - Cabling: finished in April
        - the attic is still missing
      """), ["fact||Home network: The router is in the hall", "fact|Home network: Cabling|finished in April; the attic is still missing"])
    // A summary in paragraphs.
    XCTAssertEqual(read("**Work context**\n\nSam runs a small bakery with two ovens.\n\n**Personal context**\n\nSam sails on weekends."),
                   ["fact||Work context: Sam runs a small bakery with two ovens.", "fact||Sam sails on weekends."])
    // Grouped bullets.
    XCTAssertEqual(read("- Family:\n  - Ana is my sister\n  - Two cats, Pip and Mo\n- Allergic to walnuts"),
                   ["person|Ana|Ana is my sister", "fact||Family: Two cats, Pip and Mo", "fact||Allergic to walnuts"])
    XCTAssertEqual(read("* Ana — my sister\n* Has a boat\n1. Plays the cello"), ["fact|Ana|my sister", "fact||Has a boat", "fact||Plays the cello"])
    XCTAssertEqual(read("\n \n---\n"), [])
  }

  func testASavedCopyComesBackAsItWas() {
    var g = MemoryGraph()
    g.add([.init(kind: .person, name: "Ana", note: "My sister, a vet"), .init(kind: .project, name: "Treehouse", note: "Roof next"),
           .init(kind: .todo, name: "Send pricing", note: "The spring sheet", owner: "me", due: "Friday, March 5")])
    g.remember("Ana likes oat milk in her coffee every single morning")
    g.remember("my rule: no meetings before nine")
    let copy = MemoryText.write(g), back = MemoryText.read(copy)
    XCTAssertEqual(g.news(in: back), [], copy)
    var fresh = MemoryGraph()
    fresh.add(back)
    XCTAssertEqual(fresh.nodes.count, g.nodes.count)
    XCTAssertEqual(fresh.openTodos.first?.due, "Friday, March 5")
    XCTAssertEqual(fresh.openTodos.first?.owner, "me")
    let ana = fresh.nodes.first { $0.name == "Ana" }!
    XCTAssertEqual(fresh.linked(to: ana.id).count, 1, "tied again to what names her")
  }

  func testOnlyWhatIsNewIsOfferedAndChangesShowWhatWasThere() {
    var g = MemoryGraph()
    g.add([.init(kind: .person, name: "Ana", note: "My sister, a vet in Oslo")])
    g.remember("likes black coffee")
    let news = g.news(in: [
      .init(kind: .person, name: "ana", note: "my sister, a vet"), .init(kind: .fact, name: "", note: "Likes black coffee."), .init(kind: .person, name: "Ana", note: ""),
      .init(kind: .person, name: "Ana", note: "My sister, now a teacher"), .init(kind: .person, name: "Bo", note: "A neighbor"),
    ])
    XCTAssertEqual(news.map(\.entry.note), ["My sister, now a teacher", "A neighbor"])
    XCTAssertEqual(news.map(\.was), ["My sister, a vet in Oslo", nil])
    g.add(news.map(\.entry))
    XCTAssertEqual(g.nodes.filter { $0.kind == .person }.map(\.note), ["My sister, now a teacher", "A neighbor"])
  }

  func testAFactCanBeCorrected() throws {
    var g = MemoryGraph()
    g.add([.init(kind: .person, name: "Ana", note: "My sister")])
    let n = g.remember("the spare key is under the blue pot by the door")
    g.edit(n.id, name: n.name, note: "The spare key is with Ana")
    XCTAssertEqual(g.nodes.last?.name, "The spare key is with Ana")
    XCTAssertEqual(g.linked(to: n.id).map(\.node.name), ["Ana"])
    let ana = try XCTUnwrap(g.nodes.first)
    g.edit(ana.id, name: "Anna", note: "My sister")
    XCTAssertEqual(g.nodes.first?.name, "Anna")
    g.edit(ana.id, name: " ", note: " ")
    XCTAssertEqual(g.nodes.first?.name, "Anna", "emptying it isn't forgetting it")
  }

  func testALotOfFactsStillFitAndPeopleComeFirst() throws {
    var g = MemoryGraph()
    g.add([.init(kind: .person, name: "Ana", note: "My sister")], at: Date(timeIntervalSince1970: 0))
    for i in 0..<400 { g.add([.init(kind: .fact, name: "Thing \(i)", note: String(repeating: "word ", count: 20))]) }
    let all = try XCTUnwrap(g.context(for: "who do I know?", asking: true))
    XCTAssertTrue(all.contains("Ana: My sister"))
    XCTAssertLessThan(all.count, 12_400)
    XCTAssertGreaterThan(all.count, 11_000)
    XCTAssertNotNil(g.context(for: "what should the kids eat tonight?", asking: true))
    XCTAssertNil(g.context(for: "how tall is Mount Fuji?", asking: true))
  }

  func testOneSentenceIsSaidOnce() throws {
    var g = MemoryGraph()
    g.remember("My sons are Alex and Sam, who both like chess")
    let c = try XCTUnwrap(g.context(for: "who are my sons?", asking: true))
    XCTAssertEqual(c.components(separatedBy: "sons").count, 2, c)
  }

  func testTheComputerGetsACopyAndSendsFactsBack() async throws {
    let mac = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))
    var g = MemoryGraph()
    g.add([.init(kind: .person, name: "Ana", note: "My sister")])
    let linked = try await mac.shareMemory(about: "The wearer's name is Sam.", g)
    XCTAssertEqual(linked, .init(claudeCode: true, restart: false))
    let again = try await mac.shareMemory(about: "", g)
    XCTAssertNil(again, "only the first time")
    let state = try await mac.memory()
    XCTAssertEqual(state, .init(shared: true, waiting: [], daily: true))
    let asked = try await mac.askForMemory()
    XCTAssertEqual(asked, .sent)
    try await mac.settleMemory(nil)
    try await mac.unshareMemory()
    let after = try await mac.memory()
    XCTAssertFalse(after.shared)
  }

  func testAComputerSaysWhenThereIsSomethingNew() throws {
    XCTAssertEqual(codeAlert(try JSON.parse(#"{"type":"memory","waiting":2}"#)), .memory)
  }
}
