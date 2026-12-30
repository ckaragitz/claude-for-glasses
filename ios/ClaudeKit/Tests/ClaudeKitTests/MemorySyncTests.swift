import XCTest
@testable import ClaudeKit

/// Memory that's kept in step with Claude's own every day. Everyone in here is made up.
final class MemorySyncTests: XCTestCase {
  private typealias Entry = MemoryDelta.Entry
  private func said(_ g: MemoryGraph) -> [String] { g.nodes.map(\.said) }
  private func fact(_ note: String, _ name: String = "", _ kind: MemoryNode.Kind = .fact) -> Entry { Entry(kind: kind, name: name.isEmpty ? note : name, note: note) }

  private func verdict(_ g: MemoryGraph, _ e: MemoryDelta.Entry, sync: Bool = true, asked: Bool = false) -> MemoryGraph.Verdict {
    g.verdicts(on: [OfferedFact(id: "1", entry: e, sync: sync, asked: asked)])[0]
  }

  /// What the phone does with what the daily task sends. Returns what it asks about.
  @discardableResult
  private func sync(_ g: inout MemoryGraph, _ entries: [MemoryDelta.Entry]) -> [String] {
    let all = g.verdicts(on: entries.enumerated().map { OfferedFact(id: "\($0.offset)", entry: $0.element, sync: true) })
    g.arrive(zip(entries, all).compactMap { if case .save = $1 { $0 } else { nil } })
    return zip(entries, all).compactMap { if case .ask = $1 { $0.note } else { nil } }
  }

  func testWhatCameInIsListedAndCanBeTakenBack() throws {
    var g = MemoryGraph()
    XCTAssertEqual(sync(&g, [Entry(kind: .person, name: "Ana", note: "My sister, a vet")]), [])
    g.looked()
    XCTAssertEqual(sync(&g, [Entry(kind: .person, name: "Bo", note: "A neighbor"), Entry(kind: .person, name: "ana", note: "My sister, now a teacher")]), [])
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
    sync(&g, every)
    XCTAssertEqual(g.nodes.count, 3)
    g.takeBack(try XCTUnwrap(g.nodes.first { $0.name == "Bo" }).id)
    g.looked()
    g.forget(try XCTUnwrap(g.nodes.first { $0.name == "Tea" }).id)
    XCTAssertEqual(sync(&g, every), [])
    XCTAssertEqual(g.nodes.count, 1)
    XCTAssertEqual(verdict(g, fact("The user likes green tea in the morning", "Tea")), .skip)
    // Close to it isn't the same, so it's asked about, and never saved by itself.
    XCTAssertEqual(verdict(g, fact("Waters the plants", "Bo")), .ask(was: nil))
    XCTAssertEqual(verdict(g, fact("Moved to Oslo in June", "Bo", .person)), .save(was: nil))
    // Told Claude to remember it after all.
    XCTAssertEqual(verdict(g, every[1], sync: false, asked: true), .ask(was: nil))
    let cat = fact("Is afraid of cats", "Cat")
    g.decline([cat])
    XCTAssertEqual(verdict(g, cat), .skip, "asked once, and the answer was no")
    g.add([cat])
    g.forget(g.nodes.last!.id)
    XCTAssertEqual(verdict(g, cat), .skip)
    let tea = MemoryNode(kind: .fact, name: "Tea", note: "Likes green tea in the morning")
    g.restore(tea, [])
    XCTAssertEqual(g.dropped.count, 2, "they want that one again")
  }

  func testWhatCouldContradictSomethingIsAskedAbout() {
    var g = MemoryGraph()
    g.remember("I do not eat nuts")
    g.remember("takes vitamin C")
    g.remember("the design meeting is every Tuesday at 10")
    g.remember("Ana was a vet")
    g.remember("my youngest son's name is Alex")
    for e in [fact("I eat nuts", "Nuts"), fact("Takes vitamin D", "Vitamins"), fact("The design meeting is every Thursday at 10", "Design meeting"),
              fact("The design meeting is every Tuesday at 11", "Meeting time"), fact("Ana is a vet", "Ana", .person)] {
      XCTAssertEqual(verdict(g, e), .ask(was: nil), e.note)
    }
    XCTAssertEqual(verdict(g, fact("My youngest son", "Alex", .person)), .ask(was: nil), "the same in other words")
    XCTAssertEqual(verdict(g, fact("My oldest son", "Sam", .person)), .save(was: nil))
    g.add([fact("Doesn't eat meat, but does eat fish", "Food")])
    XCTAssertEqual(verdict(g, fact("Eat fish", "Food")), .ask(was: "Doesn't eat meat, but does eat fish"))
    // The wrong one was taken back. The right one isn't mistaken for it, nor the other way around.
    g = MemoryGraph()
    let wrong = fact("Isn't allergic to peanuts", "Ana", .person), right = fact("Is allergic to peanuts", "Ana", .person)
    sync(&g, [wrong])
    g.takeBack(g.nodes[0].id)
    XCTAssertEqual(verdict(g, right), .ask(was: nil))
    g.remember("Ana is allergic to peanuts")
    XCTAssertEqual(verdict(g, wrong), .skip)
  }

  func testWhatTheySaidOrChangedIsNeverReplacedWithoutAYes() throws {
    var g = MemoryGraph()
    let done = Entry(kind: .project, name: "Treehouse", note: "Finished last week")
    sync(&g, [Entry(kind: .project, name: "Treehouse", note: "The roof is next")])
    // Claude's own words can be brought up to date, and changed twice they still go back to how it was at first.
    g.looked()
    XCTAssertEqual(sync(&g, [Entry(kind: .project, name: "Treehouse", note: "The ladder is next")]), [])
    XCTAssertEqual(sync(&g, [done]), [])
    XCTAssertEqual(g.arrived.map(\.was), ["The roof is next"])
    g.edit(g.nodes[0].id, name: "Treehouse", note: "Only the paint is missing")
    XCTAssertEqual(g.arrived, [])
    XCTAssertEqual(verdict(g, done), .skip, "what they corrected doesn't come back")
    XCTAssertEqual(verdict(g, Entry(kind: .project, name: "Treehouse", note: "Sold")), .ask(was: "Only the paint is missing"))
    g.takeBack(g.nodes[0].id)
    XCTAssertEqual(g.nodes[0].note, "Only the paint is missing")
    // The same for what they kept, and what came up in a meeting.
    g.add([Entry(kind: .person, name: "Ana", note: "My sister")])
    XCTAssertEqual(verdict(g, Entry(kind: .person, name: "Ana", note: "My cousin")), .ask(was: "My sister"))
    sync(&g, [Entry(kind: .person, name: "Bo", note: "A neighbor")])
    g.merge(MemoryDelta(entries: [Entry(kind: .person, name: "Bo", note: "Moves out in May")]))
    XCTAssertEqual(verdict(g, Entry(kind: .person, name: "Bo", note: "A colleague")), .ask(was: "Moves out in May"))
  }

  func testMoreThatCouldContradictSomething() {
    // One of Claude's own is brought up to date, against what they've said since.
    var g = MemoryGraph()
    sync(&g, [fact("Likes almonds", "Nuts")])
    g.remember("I do not eat nuts")
    XCTAssertEqual(verdict(g, fact("I eat nuts", "Nuts")), .ask(was: "Likes almonds"))
    // Two in one go that don't agree.
    g = MemoryGraph()
    XCTAssertEqual(sync(&g, [fact("I eat nuts", "Nuts"), fact("I do not eat nuts", "Diet"), fact("Has a boat", "Boat")]), ["I do not eat nuts"])
    XCTAssertEqual(g.nodes.map(\.name), ["Nuts", "Boat"])
    g.remember("I live in Oslo")
    XCTAssertEqual(verdict(g, fact("Lives in Oslo and Bergen", "Home")), .ask(was: nil))
    // Finished here, so it isn't missing here.
    g = MemoryGraph()
    g.remember("renew the passport", kind: .todo)
    g.setDone(g.nodes[0].id, true)
    XCTAssertTrue(g.shared[0].hasPrefix("[todo, done] Renew the passport"))
    XCTAssertEqual(verdict(g, fact("Needs to renew the passport", "Passport", .todo)), .ask(was: nil))
  }

  func testWhatsShownBeforeItsKept() {
    var g = MemoryGraph()
    g.add([fact("Has a red bicycle", "Bicycle"), fact("I like mint tea", "Favorite tea")])
    let sent = [fact("I do not like mint tea", "Evening tea"), fact("Has a blue bicycle", "Bicycle"), fact("Plays chess"), fact("Doesn't play chess", "Games")]
    let shown = g.compared(sent)
    XCTAssertEqual(shown.map(\.entry), sent)
    XCTAssertEqual(shown.map(\.was), [nil, "Has a red bicycle", nil, nil])
    XCTAssertEqual(shown.map(\.near), ["Favorite tea: I like mint tea", nil, nil, "Plays chess"], "what it stands in for isn't named twice")
    XCTAssertEqual(MemoryGraph().compared(Array(sent.prefix(3))).map { [$0.was, $0.near] }, [[nil, nil], [nil, nil], [nil, nil]], "nothing left to compare with")
  }

  func testUndoingAChangeKeepsTheName() {
    var g = MemoryGraph()
    sync(&g, [Entry(kind: .person, name: "Ana", note: "My sister, a vet")])
    g.looked()
    let teacher = Entry(kind: .person, name: "Ana", note: "Ana is my sister, now a teacher")
    sync(&g, [teacher])
    g.takeBack(g.nodes[0].id)
    XCTAssertEqual(said(g), ["Ana: My sister, a vet"])
    XCTAssertEqual(verdict(g, teacher), .skip)
    XCTAssertEqual(verdict(g, Entry(kind: .person, name: "Ana", note: "My cousin")), .ask(was: "My sister, a vet"), "they chose that one")
  }

  func testAnythingButTheDailyTaskWaitsForAYes() {
    let g = MemoryGraph()
    XCTAssertEqual(verdict(g, fact("Has a boat"), sync: false), .ask(was: nil))
    XCTAssertEqual(verdict(g, fact("Has a boat"), sync: false, asked: true), .ask(was: nil))
    XCTAssertEqual(verdict(g, fact("Has a boat")), .save(was: nil))
  }

  func testUndoingOneChangeLeavesTheRest() {
    var g = MemoryGraph()
    g.add([Entry(kind: .person, name: "Ana", note: "My sister"), Entry(kind: .project, name: "Treehouse", note: "The roof is next")])
    let before = g
    g.add([Entry(kind: .person, name: "Ana", note: "My sister, a vet"), Entry(kind: .person, name: "Bo", note: "Helps with the Treehouse"), Entry(kind: .fact, name: "Tea", note: "Green")])
    let after = g
    XCTAssertEqual(g.links.count, 1)
    // Something else happens in between: one comes in, one is changed, and one is about what will be gone.
    g.arrive([Entry(kind: .fact, name: "Boat", note: "Has a small boat")])
    g.edit(g.nodes.first { $0.name == "Tea" }!.id, name: "Tea", note: "Black")
    g.remember("Bo likes cake")
    g.undo(from: after, to: before)
    XCTAssertEqual(said(g), ["Ana: My sister", "Treehouse: The roof is next", "Tea: Black", "Boat: Has a small boat", "Bo likes cake"])
    XCTAssertEqual(g.links, [])
    XCTAssertEqual(g.arrived.map(\.node.name), ["Boat"])
    XCTAssertEqual(verdict(g, Entry(kind: .person, name: "Bo", note: "Helps with the Treehouse")), .skip, "what was undone doesn't come in by itself")
    // What they've rewritten since is still theirs.
    var h = MemoryGraph()
    sync(&h, [Entry(kind: .project, name: "Treehouse", note: "The roof is next")])
    let early = h
    h.add([Entry(kind: .fact, name: "Tea", note: "Green")])
    let late = h
    h.edit(h.nodes[0].id, name: "Treehouse", note: "Only the paint is missing")
    h.undo(from: late, to: early)
    XCTAssertEqual(verdict(h, Entry(kind: .project, name: "Treehouse", note: "Sold")), .ask(was: "Only the paint is missing"))
  }

  func testAnOlderFileOpensAndWhatWasForgottenLeavesNoWords() throws {
    let old = #"{"nodes":[{"id":"1","kind":"person","name":"Ana","note":"My sister","updated":0}],"links":[]}"#
    var g = try JSONDecoder().decode(MemoryGraph.self, from: Data(old.utf8))
    XCTAssertEqual(said(g), ["Ana: My sister"])
    sync(&g, [Entry(kind: .person, name: "Bo", note: "A neighbor")])
    g.forget("1")
    let file = try JSONEncoder().encode(g)
    XCTAssertFalse(String(decoding: file, as: UTF8.self).lowercased().contains("sister"))
    let back = try JSONDecoder().decode(MemoryGraph.self, from: file)
    XCTAssertEqual(back, g)
    XCTAssertEqual(back.arrived.map(\.node.name), ["Bo"])
    XCTAssertEqual(verdict(back, Entry(kind: .person, name: "Ana", note: "My sister")), .skip, "it still knows it after a restart")
    // A damaged list of what came in doesn't cost the memory itself.
    let odd = #"{"nodes":[],"links":[],"arrivals":7,"dropped":"x","fromClaude":{},"salt":-1}"#
    XCTAssertEqual(try JSONDecoder().decode(MemoryGraph.self, from: Data(odd.utf8)), MemoryGraph())
  }

  func testAThousandAtOnceAreAllListedAndItsQuick() {
    var g = MemoryGraph()
    let many = (0..<1000).map { Entry(kind: $0 % 5 == 0 ? .person : .fact, name: "Thing\($0)", note: "word\($0 * 7) about\($0) something\($0 * 3)") }
    let start = Date()
    XCTAssertEqual(sync(&g, many), [])
    XCTAssertEqual(g.arrived.count, 1000)
    XCTAssertEqual(sync(&g, many), [])
    XCTAssertEqual(g.nodes.count, 1000)
    XCTAssertLessThan(Date().timeIntervalSince(start), 30)
    print("1,000 facts, twice: \(Date().timeIntervalSince(start)) s")
  }
}
