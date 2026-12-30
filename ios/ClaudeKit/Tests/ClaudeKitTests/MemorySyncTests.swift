import XCTest
@testable import ClaudeKit

/// Memory that's kept in step with Claude's own, without a yes for each thing. Everyone in here is made up.
final class MemorySyncTests: XCTestCase {
  private typealias Entry = MemoryDelta.Entry
  private func said(_ g: MemoryGraph) -> [String] { g.nodes.map(\.said) }

  /// What the phone does with what the Claude app sends.
  @discardableResult
  private func sync(_ g: inout MemoryGraph, _ entries: [MemoryDelta.Entry]) -> Int {
    let news = g.fresh(in: entries)
    g.arrive(news.map(\.entry))
    return news.count
  }

  func testWhatCameInIsListedAndCanBeTakenBack() throws {
    var g = MemoryGraph()
    g.add([Entry(kind: .person, name: "Ana", note: "My sister, a vet")])
    XCTAssertEqual(sync(&g, [Entry(kind: .person, name: "Bo", note: "A neighbor"), Entry(kind: .person, name: "ana", note: "My sister, now a teacher")]), 2)
    XCTAssertEqual(g.arrived.map(\.node.note), ["My sister, now a teacher", "A neighbor"], "changes first")
    XCTAssertEqual(g.arrived.map(\.was), ["My sister, a vet", nil])
    // Something of their own in between stays as it is.
    g.remember("The spare key is with Bo")
    for a in g.arrived { g.takeBack(a.id) }
    XCTAssertEqual(said(g), ["Ana: My sister, a vet", "The spare key is with Bo"])
    XCTAssertEqual(g.arrived, [])
    XCTAssertEqual(g.links.count, 0, "nothing hangs on what's gone")
  }

  func testWhatTheyTookBackOrForgotDoesNotComeInAgain() throws {
    var g = MemoryGraph()
    let every = [Entry(kind: .person, name: "Bo", note: "A neighbor who waters the plants"), Entry(kind: .fact, name: "Tea", note: "Likes green tea in the morning"),
                 Entry(kind: .fact, name: "Boat", note: "Has a small boat on the lake")]
    XCTAssertEqual(sync(&g, every), 3)
    g.takeBack(try XCTUnwrap(g.nodes.first { $0.name == "Bo" }).id)
    g.looked()
    g.forget(try XCTUnwrap(g.nodes.first { $0.name == "Tea" }).id)
    XCTAssertEqual(sync(&g, every), 0)
    // Claude never writes it the same way twice.
    XCTAssertEqual(sync(&g, [Entry(kind: .fact, name: "Bo the neighbor", note: "Waters the plants"), Entry(kind: .fact, name: "Morning tea", note: "The user likes green tea in the morning")]), 0)
    // Something else about the same person is new.
    XCTAssertEqual(sync(&g, [Entry(kind: .person, name: "Bo", note: "Moved to Oslo in June")]), 1)
    let cat = Entry(kind: .fact, name: "Cat", note: "Is afraid of cats")
    g.decline([cat])
    XCTAssertEqual(sync(&g, [cat]), 0, "asked once, and the answer was no")
    // They want it after all.
    g.remember("I like green tea in the morning")
    g.forget(g.nodes.last!.id)
    XCTAssertEqual(sync(&g, [every[1]]), 0)
    g.add([Entry(kind: .fact, name: "Tea", note: "Likes green tea in the morning")])
    XCTAssertTrue(g.nodes.contains { $0.name == "Tea" })
    g.forget(g.nodes.last!.id)
    g.restore(MemoryNode(kind: .fact, name: "Tea", note: "Likes green tea in the morning"), [])
    XCTAssertEqual(g.fresh(in: [Entry(kind: .fact, name: "Tea", note: "Green tea in the morning, always, with honey")]).count, 1)
  }

  func testATakenBackCorrectionStaysAway() throws {
    var g = MemoryGraph()
    g.add([Entry(kind: .project, name: "Treehouse", note: "The roof is next")])
    let wrong = Entry(kind: .project, name: "Treehouse", note: "Finished last week")
    XCTAssertEqual(sync(&g, [wrong]), 1)
    g.takeBack(g.nodes[0].id)
    XCTAssertEqual(g.nodes[0].note, "The roof is next")
    XCTAssertEqual(sync(&g, [wrong]), 0)
    XCTAssertEqual(sync(&g, [Entry(kind: .project, name: "Treehouse", note: "The roof is done, the ladder is next")]), 1)
    // Changed twice before they looked: back to how it was at first.
    XCTAssertEqual(sync(&g, [Entry(kind: .project, name: "Treehouse", note: "Sold to a neighbor")]), 1)
    XCTAssertEqual(g.arrived.map(\.was), ["The roof is next"])
    // Once they've changed it themselves, it's theirs.
    g.edit(g.nodes[0].id, name: "Treehouse", note: "The ladder is next")
    XCTAssertEqual(g.arrived, [])
    g.takeBack(g.nodes[0].id)
    XCTAssertEqual(g.nodes[0].note, "The ladder is next")
  }

  func testTheSameInOtherWordsIsNotNewButAChangeIs() {
    var g = MemoryGraph()
    g.remember("my youngest son's name is Alex")
    g.remember("the design meeting is every Tuesday at 10")
    XCTAssertEqual(sync(&g, [Entry(kind: .person, name: "Alex", note: "My youngest son")]), 0)
    XCTAssertEqual(sync(&g, [Entry(kind: .person, name: "Sam", note: "My oldest son")]), 1)
    XCTAssertEqual(sync(&g, [Entry(kind: .fact, name: "Design meeting", note: "The design meeting is every Thursday at 10")]), 1)
    XCTAssertEqual(sync(&g, [Entry(kind: .fact, name: "Meeting time", note: "The design meeting is every Tuesday at 11")]), 1, "a number is a difference")
    g.remember("I eat nuts")
    XCTAssertEqual(sync(&g, [Entry(kind: .fact, name: "Nuts", note: "I do not eat nuts")]), 1, "so is a not")
  }

  func testAnOlderFileOpensAndWhatWasForgottenLeavesNoWords() throws {
    let old = #"{"nodes":[{"id":"1","kind":"person","name":"Ana","note":"My sister","updated":0}],"links":[]}"#
    var g = try JSONDecoder().decode(MemoryGraph.self, from: Data(old.utf8))
    XCTAssertEqual(said(g), ["Ana: My sister"])
    sync(&g, [Entry(kind: .person, name: "Bo", note: "A neighbor")])
    g.forget("1")
    let file = try JSONEncoder().encode(g)
    XCTAssertFalse(String(decoding: file, as: UTF8.self).lowercased().contains("sister"))
    var back = try JSONDecoder().decode(MemoryGraph.self, from: file)
    XCTAssertEqual(back, g)
    XCTAssertEqual(back.arrived.map(\.node.name), ["Bo"])
    XCTAssertEqual(sync(&back, [Entry(kind: .person, name: "Ana", note: "My sister")]), 0, "it still knows it after a restart")
    // A damaged list of what came in doesn't cost the memory itself.
    let odd = #"{"nodes":[],"links":[],"arrivals":7,"dropped":"x","salt":-1}"#
    XCTAssertEqual(try JSONDecoder().decode(MemoryGraph.self, from: Data(odd.utf8)), MemoryGraph())
  }

  func testALotAtOnceIsQuick() {
    var g = MemoryGraph()
    let many = (0..<500).map { Entry(kind: $0 % 5 == 0 ? .person : .fact, name: "Thing number \($0)", note: "Something about it that takes a few more words, \($0 * 7)") }
    let start = Date()
    XCTAssertEqual(sync(&g, many), 500)
    XCTAssertEqual(sync(&g, many), 0)
    XCTAssertEqual(g.arrived.count, 500)
    XCTAssertLessThan(Date().timeIntervalSince(start), 10)
  }
}
