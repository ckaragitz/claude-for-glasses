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

  func testMuchAboutTheSameThingComesInWithoutQuestions() {
    // As Claude writes them: several facts on each subject, some of them short.
    let boat = [fact("I own a small sailing boat with a blue hull", "My boat"), fact("My boat's engine stalls at full speed since I changed the fuel pump", "Boat trouble"),
                fact("I keep my boat at the harbor in Molde", "Boat harbor"), fact("I'm looking for a buyer for my boat", "Boat sale", .todo), fact("My boat", "Blue Gull", .project)]
    let cafe = [fact("I'm opening a cafe near the station", "Cafe", .project), fact("I decided the cafe opens at seven", "Cafe hours", .decision), fact("I decided the cafe serves no alcohol", "Cafe menu", .decision),
                fact("Ola runs the cafe with me", "Ola", .person), fact("The cafe needs a new oven", "Cafe oven", .todo), fact("I'm sorting out the cafe's lease", "Cafe lease", .todo)]
    let work = [fact("I'm a nurse at the city hospital", "My job"), fact("I work nights at the hospital every other week", "Night shifts"), fact("Kari is my manager at the hospital", "Kari", .person),
                fact("I worked at a school before the hospital", "Earlier job"), fact("I run a reading group for nurses", "Reading group", .project)]
    var g = MemoryGraph()
    XCTAssertEqual(sync(&g, boat + cafe), [])
    // The next day, about things that are here already.
    XCTAssertEqual(sync(&g, work + [fact("My boat needs a new sail", "Boat sail", .todo), fact("The cafe has twelve seats", "Cafe seats")]), [])
    // Two people can have a lot in common.
    XCTAssertEqual(sync(&g, [fact("My cousin, a baker in Molde", "Per", .person), fact("My cousin, a baker in Molde too", "Liv", .person)]), [])
    // What may not be true next to it still asks.
    for e in [fact("The cafe serves alcohol", "Cafe drinks"), fact("I keep my boat at the harbor in Bergen", "Boat place"), fact("I don't own a boat", "No boat")] {
      XCTAssertEqual(verdict(g, e), .ask(was: nil), e.note)
      XCTAssertNotNil(g.compared([e])[0].near)
    }
    // So does anything like what they said themselves.
    g.remember("the cafe closes on Mondays")
    XCTAssertEqual(verdict(g, fact("The cafe closes early on Mondays in winter", "Cafe winter")), .ask(was: nil))
  }

  func testFactsWithTheSameNameGoTogether() throws {
    func more(_ note: String, _ name: String = "Boat", _ kind: MemoryNode.Kind = .project) -> Entry { Entry(kind: kind, name: name, note: note, adds: true) }
    var g = MemoryGraph()
    // The helper puts what comes in one call on a line each. Two calls are two entries.
    XCTAssertEqual(sync(&g, [more("It has a blue hull\nThe engine is from 1994"), more("I bought it from Per"), more("A vet", "Ana", .person)]), [])
    XCTAssertEqual(g.nodes.map(\.note), ["It has a blue hull\nThe engine is from 1994\nI bought it from Per", "A vet"])
    XCTAssertEqual(g.shared.filter { $0.contains("Boat") }.count, 1)
    XCTAssertTrue(g.shared.contains { $0.contains("Boat: It has a blue hull. The engine is from 1994. I bought it from Per (noted") }, "\(g.shared)")
    // The next day: what's known is left out, and what's new goes with it.
    g.looked()
    let next = more("The engine is from 1994\nThe mast is made of ash")
    XCTAssertEqual(verdict(g, more("I bought it from Per")), .skip)
    XCTAssertEqual(verdict(g, next), .save(was: nil))
    sync(&g, [next])
    XCTAssertEqual(g.nodes[0].note, "It has a blue hull\nThe engine is from 1994\nI bought it from Per\nThe mast is made of ash")
    XCTAssertEqual(g.arrived.map(\.added), ["The mast is made of ash"])
    XCTAssertEqual(g.arrived.map(\.changed), [false], "nothing was replaced")
    // Undo takes away only that, and it doesn't come back, alone or with others.
    g.takeBack(g.nodes[0].id)
    XCTAssertEqual(g.nodes[0].note, "It has a blue hull\nThe engine is from 1994\nI bought it from Per")
    XCTAssertEqual(verdict(g, next), .skip)
    XCTAssertEqual(verdict(g, more("The mast is made of ash\nIt sleeps four")), .ask(was: nil))
    XCTAssertEqual(sync(&g, [more("It sleeps four")]), [], "still Claude's, so it can go on")
    // What doesn't go with a fact by the same name asks, and says which.
    let other = more("The engine is not from 1994")
    XCTAssertEqual(verdict(g, other), .ask(was: nil))
    XCTAssertEqual(g.compared([other])[0].near, "Boat: The engine is from 1994")
    // A correction that knows only one thing doesn't take the rest away by itself, in a meeting neither.
    let sold = Entry(kind: .project, name: "Boat", note: "Sold in May")
    XCTAssertEqual(verdict(g, sold), .ask(was: g.nodes[0].note))
    XCTAssertEqual(verdict(g, Entry(kind: .project, name: "Boat", note: "It has a red hull now, the engine is from 1994, I bought it from Per, and it sleeps four")), .save(was: g.nodes[0].note))
    g.merge(MemoryDelta(entries: [sold]))
    XCTAssertEqual(MemoryGraph.lines(g.nodes[0].note).count, 5)
    XCTAssertEqual(g.news(in: [Entry(kind: .project, name: "Boat", note: "Needs paint")]).map(\.was), [nil])
    // They said yes to replacing it all.
    g.add([sold])
    XCTAssertEqual(g.nodes[0].note, "Sold in May")
  }

  func testTwoProjectsCanHaveTheSameSaidOfThem() {
    var g = MemoryGraph()
    let words = ["Boat", "Shed", "Cafe"].map { Entry(kind: .project, name: $0, note: "Made of oak\nPaid for", adds: true) }
    XCTAssertEqual(sync(&g, words), [])
    XCTAssertEqual(g.nodes.map(\.name), ["Boat", "Shed", "Cafe"])
    XCTAssertEqual(verdict(g, Entry(kind: .project, name: "Kayak", note: "Paid for", adds: true)), .save(was: nil))
    XCTAssertEqual(verdict(g, words[1]), .skip)
    // The same under a name of Claude's own making is a repeat.
    XCTAssertEqual(verdict(g, fact("Boat is made of oak", "Boat material")), .ask(was: nil))
  }

  func testALotAboutOneThingLeavesRoomForTheRest() throws {
    var g = MemoryGraph()
    let many = (1...150).map { "Fact \($0) " + String(repeating: "word ", count: 25) + ($0 == 9 ? "mast" : "") }
    g.add([Entry(kind: .project, name: "Boat", note: many.joined(separator: "\n")), Entry(kind: .person, name: "Per", note: "Sold me the boat")])
    let said = try XCTUnwrap(g.context(for: "How is the mast of my boat?"))
    XCTAssertTrue(said.contains("Fact 9 ") && said.contains("Fact 150 ") && said.contains("There's more about this.") && said.contains("Per: Sold me the boat"), said)
    XCTAssertLessThan(said.count, 12_100)
    // A copy they saved brings all of it back on another phone.
    g.add([Entry(kind: .todo, name: "Paint", note: "White for the hull\nBlack for the mast", owner: "me", due: "Friday"),
           Entry(kind: .person, name: "Ana", note: "Ana is my sister\nLives in Oslo")])
    var other = MemoryGraph()
    other.add(MemoryText.read(MemoryText.write(g)))
    XCTAssertEqual(Set(other.nodes.map(\.note)), Set(g.nodes.map { $0.note.replacingOccurrences(of: " \n", with: "\n").trimmingCharacters(in: .whitespaces) }))
    XCTAssertEqual(other.nodes.filter { $0.kind == .todo }.map(\.owner), ["me"])
    XCTAssertEqual(Set(other.nodes.map(\.name)), ["Boat", "Per", "Paint", "Ana"])
    XCTAssertEqual(g.news(in: MemoryText.read(MemoryText.write(g))), [])
  }

  func testForgettingOrFinishingOneOfSeveral() throws {
    var g = MemoryGraph()
    let boat = "It has a blue hull\nThe engine is from 1994\nI bought it from Per"
    g.add([Entry(kind: .project, name: "Boat", note: boat), Entry(kind: .todo, name: "Garden", note: "Prune the roses\nOrder new soil", owner: "me")])
    let before = g
    // "Forget that the engine is from 1994"
    var hit = try XCTUnwrap(g.pick("the engine is from 1994"))
    XCTAssertEqual([hit.node.name, hit.fact], ["Boat", "The engine is from 1994"])
    let at = try XCTUnwrap(g.forget("The engine is from 1994", in: hit.node.id))
    XCTAssertEqual(g.nodes[0].note, "It has a blue hull\nI bought it from Per")
    XCTAssertEqual(verdict(g, Entry(kind: .project, name: "Boat", note: "The engine is from 1994", adds: true)), .skip, "it doesn't come back")
    g.restore("The engine is from 1994", in: hit.node.id, at: at)
    XCTAssertEqual(g, before, "undone")
    // "Forget the boat" is all of it, and "forget that" is what came in last.
    XCTAssertNil(try XCTUnwrap(g.pick("boat")).fact)
    g.arrive([Entry(kind: .project, name: "Boat", note: "It sleeps four", adds: true)], at: Date(timeIntervalSinceNow: 9))
    XCTAssertEqual(g.pick("")?.fact, "It sleeps four")
    XCTAssertNil(MemoryGraph().pick(""))
    // One to-do is done, and the other one isn't.
    hit = try XCTUnwrap(g.pick("order the new soil", kind: .todo))
    let done = try XCTUnwrap(g.finish("Order new soil", in: hit.node.id))
    XCTAssertEqual(g.openTodos.map(\.note), ["Prune the roses"])
    XCTAssertEqual(verdict(g, Entry(kind: .todo, name: "Garden", note: "Order new soil", adds: true)), .skip)
    g.reopen(done.id, "Order new soil", in: hit.node.id, at: done.at)
    XCTAssertEqual(g.openTodos.map(\.note), ["Prune the roses\nOrder new soil"])
    XCTAssertNil(g.forget("Something else", in: hit.node.id))
    // A second line under something they said themselves.
    g = MemoryGraph()
    g.remember("buy milk", kind: .todo)
    g.edit(g.nodes[0].id, name: g.nodes[0].name, note: "Buy milk\nGet eggs")
    XCTAssertEqual(g.nodes[0].name, "Buy milk")
  }

  func testACorrectionTakesAwayOnlyWhatItCorrects() {
    func boat(_ note: String) -> Entry { Entry(kind: .project, name: "Boat", note: note) }
    let was = "It has a blue hull\nThe engine is from 1994"
    var g = MemoryGraph()
    sync(&g, [boat(was)])
    // It corrects the engine, and says nothing about the hull.
    let engine = boat("The engine is from 1995")
    XCTAssertEqual(verdict(g, engine), .ask(was: was))
    XCTAssertEqual(verdict(g, boat("It has a blue hull\nThe engine is from 1995")), .save(was: was))
    XCTAssertEqual(verdict(g, boat("It has a blue hull. The engine was replaced by an electric one")), .save(was: was))
    // One that only leaves something out is asked about too.
    XCTAssertEqual(verdict(g, boat("It has a blue hull")), .ask(was: was))
    XCTAssertEqual(verdict(g, boat(was)), .skip)
    XCTAssertEqual(verdict(g, boat("It has a blue hull. The engine is from 1994.")), .skip)
    // Asked once. After a no, or an undo, the same one doesn't ask again.
    let less = boat("It has a blue hull"), other = boat("It has a blue hull\nThe engine is electric")
    var no = g
    no.looked()
    no.decline([less])
    XCTAssertEqual(verdict(no, less), .skip)
    XCTAssertEqual(verdict(no, engine), .ask(was: was))
    no.arrive([other])
    no.takeBack(no.nodes[0].id)
    XCTAssertEqual(no.nodes[0].note, was)
    XCTAssertEqual(verdict(no, other), .skip)
    no.add([less])
    XCTAssertEqual(verdict(no, boat("The engine is from 1994")), .ask(was: "It has a blue hull"), "they said yes after all")
    // In a meeting, or in an answer they paste, that's just something they have already.
    XCTAssertEqual(g.news(in: [boat("It has a blue hull")]), [])
    var met = g
    met.merge(MemoryDelta(entries: [boat("It has a blue hull"), engine]))
    XCTAssertEqual(met.nodes[0].note, was + "\nThe engine is from 1995")
    // They said yes to it, and to something the task sent about it before.
    g.add([Entry(kind: .project, name: "Boat", note: "It sleeps four", adds: true), boat("It has a blue hull")])
    XCTAssertEqual(g.nodes[0].note, "It has a blue hull\nIt sleeps four")
  }

  func testWhatGoesWithTheirOwnWordsAsks() throws {
    var g = MemoryGraph()
    g.add([Entry(kind: .person, name: "Bo", note: "A neighbor")])
    let e = Entry(kind: .person, name: "Bo", note: "Waters the plants", adds: true)
    XCTAssertEqual(verdict(g, e), .ask(was: nil))
    XCTAssertEqual(g.compared([e]), [.init(entry: e, near: "Bo: A neighbor")])
    var kept = g
    kept.add([e])
    XCTAssertEqual(kept.nodes.map(\.note), ["A neighbor\nWaters the plants"])
    XCTAssertEqual(verdict(kept, e), .skip)
    // Undoing that doesn't drop what was there.
    let after = kept
    kept.undo(from: after, to: g)
    XCTAssertEqual(kept.nodes.map(\.note), ["A neighbor"])
    XCTAssertEqual(kept.dropped.count, 1)
    g.decline([e])
    XCTAssertEqual(verdict(g, e), .skip)
    // Changing one line leaves the others as they are, and the old one doesn't come back.
    g.add([e])
    g.edit(g.nodes[0].id, name: "Bo", note: "A neighbor\nWaters the garden")
    XCTAssertEqual(verdict(g, e), .skip)
    XCTAssertEqual(g.dropped.count, 1)
    // A copy they pasted back in has it all on one line.
    XCTAssertEqual(g.news(in: MemoryText.read(MemoryText.write(g))), [])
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
