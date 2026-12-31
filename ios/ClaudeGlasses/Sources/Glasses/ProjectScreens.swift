import ClaudeKit
import MWDATDisplay
import UIKit

// Claude Projects: the orchestrator as a star, its threads as circles around it, and each of them a press away.
// Keep this file free of `import SwiftUI`, like GlassesScreens.swift.

enum ProjectView: Equatable, Sendable {
  /// Every project.
  case all
  /// One project: its star and its threads.
  case one(String)
  /// All of its threads, as a list.
  case threads(String)
  case thread(ProjectSpot)
  /// What a thread wants to know, or wants to do.
  case ask(ProjectSpot)
  /// Making sure, before a thread merges its pull request.
  case merge(ProjectSpot)
  /// Threads the orchestrator would start.
  case ideas(String)
  /// Everything that waits for them, one at a time.
  case catchUp
  /// Something needs them now. The card comes right after.
  case moment(ProjectSpot)
  /// They just said something to it, and this is what comes of it.
  case told(ProjectSpot)
  /// More than one has the name they said.
  case which

  var spot: ProjectSpot? {
    switch self {
    case .one(let p), .threads(let p), .ideas(let p): ProjectSpot(p)
    case .thread(let s), .ask(let s), .merge(let s), .moment(let s), .told(let s): s
    case .all, .catchUp, .which: nil
    }
  }

  /// It came up by itself, or asks something. There's no going back to one of those.
  var isCard: Bool { switch self { case .ask, .moment, .merge, .which: true; default: false } }

  /// For a report that anyone can read, so without names.
  var called: String {
    switch self {
    case .all: "The list of projects"
    case .one: "A project"
    case .threads: "The threads of a project"
    case .thread: "A thread"
    case .ask: "A thread that needs them"
    case .merge: "A question before merging"
    case .ideas: "Suggested threads"
    case .catchUp: "Catching up on projects"
    case .moment: "A thread that just asked"
    case .told: "A message to a project"
    case .which: "A choice of projects"
    }
  }
}

/// All there is to know about projects for the glasses.
struct ProjectsPanel: Equatable, Sendable {
  /// What needs them first, then the one with the newest news.
  var boards: [ProjectBoard] = []
  /// The last thing they said to one of them.
  var told: ToldPanel? = nil
  var choices: [ProjectSpot] = []
  /// They want to be able to merge from here.
  var merging = false
  /// "2 running", for the sessions that belong to no project.
  var others: String? = nil
  /// Their computer isn't answering, so this is how it was.
  var offline = false

  func board(_ id: String) -> ProjectBoard? { boards.first { $0.id == id } }
}

struct ToldPanel: Equatable, Sendable {
  var spot: ProjectSpot
  var text: String
  var at = Date()
  /// It's on its way to their computer.
  var sending = true
  /// It's in the middle of something, and hears it as soon as it stops for a moment.
  var later = false
  /// They only asked if it needs them.
  var needMe = false
  /// It had asked them something.
  var answers = false
  var answer: ProjectAnswer? = nil
}

/// What they can press. An answer carries the question it was drawn with, so it never counts for a newer one.
enum ProjectPress: Equatable, Sendable {
  /// A thread, or the card with what it needs.
  case open(ProjectSpot)
  case say(ProjectSpot)
  case answer(ProjectSpot, ask: String, String)
  case decide(ProjectSpot, ask: String, allow: Bool)
  case needMe(ProjectSpot), stop(ProjectSpot), retry(ProjectSpot), merge(ProjectSpot)
  case start(String, idea: String), startAll(String)
  case catchUp
}

extension GlassesScreens {
  /// What a screen shows of the projects. Nothing is drawn again while this stays the same.
  static func visible(_ screen: GlassesScreen, _ boards: [ProjectBoard]) -> [String] {
    func look(_ t: ProjectThread) -> String { "\(t.id)\(t.title)\(ThreadLook(t))" }
    func all(_ t: ProjectThread?) -> [String] {
      guard let t else { return [] }
      return [look(t), t.status(), t.last?.text ?? t.note, "\(t.steps)", "\(String(describing: t.ask))", "\(String(describing: t.pull))", t.stopped ?? "", "\(t.hears)"]
    }
    guard let v = screen.projectView else { return screen == .home ? [boards.status] + boards.flatMap { $0.dots(5).map(\.rawValue) } : [] }
    guard let spot = v.spot, let b = boards.first(where: { $0.id == spot.project }) else {
      return boards.flatMap { b in [b.id, b.name, b.status()] + b.dots(3).map(\.rawValue) } + (v == .catchUp ? boards.catchUp.flatMap { all($0.thread) } : [])
    }
    switch v {
    case .one, .ideas,
         .told where spot.isLead: return [b.name, b.tally ?? "", "\(b.ideas)", "\(String(describing: b.resting?.until))"] + all(b.lead) + all(b.waiting.first) + b.branches().map { if case .thread(let t) = $0 { look(t) } else if case .rest(let r) = $0 { r.map(look).joined() } else { "" } }
    case .threads: return [b.name] + b.sorted.flatMap { [look($0), $0.status()] }
    default: return [b.name] + all(b.thread(spot.thread)) + [b.word(to: spot.thread)?.text ?? ""]
    }
  }

  @MainActor
  static func projects(_ s: GlassesSnapshot, _ v: ProjectView, _ act: GlassesActions) -> FlexBox {
    let p = s.projects ?? ProjectsPanel()
    // One that's gone leaves the list.
    guard let spot = v.spot else {
      switch v {
      case .catchUp: return catchUp(s, p, act)
      case .which: return whichProject(s, p, act)
      default: return projectList(s, p, act)
      }
    }
    guard let b = p.board(spot.project), let t = b.thread(spot.thread) else { return projectList(s, p, act) }
    switch v {
    case .one: return project(s, b, act)
    case .threads: return threads(s, b, act)
    case .thread where t.state == .needs && t.ask != nil, .ask where t.ask != nil: return threadAsk(s, b, t, act)
    case .merge: return merge(s, b, t, act)
    case .ideas: return b.ideas.isEmpty ? project(s, b, act) : suggested(s, b, act)
    case .moment: return moment(b, t, act)
    case .told: return p.told.flatMap { $0.spot == spot ? toldIt(s, b, t, $0, act) : nil } ?? (spot.isLead ? project(s, b, act) : thread(s, p, b, t, act))
    default: return spot.isLead ? project(s, b, act) : thread(s, p, b, t, act)
    }
  }

  // MARK: Pieces

  @MainActor
  static func art(_ a: Art) -> [any ViewComponent] { ArtPicture.image(a).map { [Image(image: $0, sizePreset: .fill)] } ?? [] }

  /// A picture as small as an icon.
  @MainActor
  static func small(_ a: Art) -> any ViewComponent { mark(ArtPicture.image(a)) }

  /// A dot for each thread.
  @MainActor
  static func dots(_ styles: [ThreadLook.Style]) -> FlexBox {
    FlexBox(direction: .row, spacing: 0, crossAlignment: .center) { for d in styles { small(Art.dot(d)) } }.flexShrink(0)
  }

  /// "Projects", in place of Code on the home screen, with a dot for each thread that's on.
  @MainActor
  static func projectsTile(_ p: ProjectsPanel, _ s: GlassesSnapshot, _ act: GlassesActions) -> any ViewComponent {
    let all = p.boards.flatMap { b in b.dots(5) }, order = ThreadLook.Style.allCases
    return FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(mark(for: .code, s.tick))
      FlexBox(direction: .column, spacing: 2) {
        Text("Projects", style: .body)
        Text(p.offline ? "\(s.code?.label ?? "Your computer") is asleep" : p.boards.status, style: .meta, color: .secondary)
      }.flexGrow(1).flexShrink(1)
      if !p.offline { dots(Array(all.sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! }.prefix(5))) }
    }
    .padding(14).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in act.show(.projects(.all)) } }
  }

  @MainActor
  static func show(_ to: String, _ v: ProjectView, _ act: GlassesActions, style: ButtonStyle = .secondary, icon: IconName? = nil) -> Button {
    Button(label: to, style: style, iconName: icon) { Task { @MainActor in act.show(.projects(v)) } }
  }

  @MainActor
  static func press(_ label: String, _ p: ProjectPress, _ act: GlassesActions, style: ButtonStyle = .secondary, icon: IconName? = nil) -> Button {
    Button(label: label, style: style, iconName: icon) { Task { @MainActor in act.project(p) } }
  }

  @MainActor
  static func listed(_ picture: any ViewComponent, _ title: String, _ sub: String?, trailing: [any ViewComponent] = [], _ go: @escaping @Sendable @MainActor () -> Void) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      picture
      FlexBox(direction: .column, spacing: 0) {
        Text(head(title, trailing.isEmpty ? 36 : 30), style: .body)
        if let sub { Text(head(sub, trailing.isEmpty ? 40 : 32), style: .meta, color: .secondary) }
      }.flexGrow(1).flexShrink(1)
      for t in trailing { t }
    }
    .padding(10).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in go() } }
  }

  /// When it was, in a way that stays true for as long as the screen is up.
  static func at(_ d: Date, _ s: GlassesSnapshot) -> String { s.now.timeIntervalSince(d) < 60 ? "Just now" : ClaudeKit.clock(d, now: s.now) }

  static func projectPages(_ p: ProjectsPanel) -> Int { max(1, (p.boards.count + (p.others == nil ? 0 : 1) + 3) / 4) }
  static func threadPages(_ b: ProjectBoard) -> Int { max(1, (b.threads.count + 3) / 4) }

  // MARK: Screens

  @MainActor
  static func projectList(_ s: GlassesSnapshot, _ p: ProjectsPanel, _ act: GlassesActions) -> FlexBox {
    let pages = projectPages(p), at = min(s.page, pages - 1), here = p.boards.dropFirst(at * 4).prefix(4)
    let waiting = !p.boards.catchUp.isEmpty
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header("Projects", trailing: [p.offline ? "\(s.code?.label ?? "Mac") is asleep" : p.boards.isEmpty ? nil : p.boards.status, pages > 1 ? "\(at + 1)/\(pages)" : nil].compactMap { $0 }.joined(separator: " · "), image: mark(for: .code))
      if p.boards.isEmpty {
        Text("No projects yet", style: .heading)
        Text("They show up here as soon as one of their threads does something. Your iPhone shows how to connect them.", style: .body, color: .secondary)
      }
      for b in here {
        listed(small(Art.tile(b)), b.name, "\(b.status(now: s.now)) · \(Self.at(b.at, s))", trailing: [dots(b.dots(3))]) { act.show(.projects(.one(b.id))) }
      }
      if let others = p.others, at == pages - 1 {
        listed(mark(computer), "Other sessions", others) { act.show(.code) }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if waiting { press("Catch up", .catchUp, act, style: .primary, icon: .checkmark).actionRole(.primary) }
        else { Button(label: "Talk", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary) }
        back("Home", .home, act)
        if at < pages - 1 { Button(label: "More", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.page(1) } } }
      }
    }
  }

  /// One place under the star: a thread, or the ones there's no room for.
  struct Column: Sendable {
    var look: ThreadLook
    var name = "", strong = false
    var rest: [ThreadLook] = []
    var press: ProjectPress?
    init(_ b: ProjectBoard, _ t: ProjectThread, strong: Bool = false) { look = ThreadLook(t); name = t.title; self.strong = strong; press = .open(ProjectSpot(b.id, t.id)) }
    init(rest: [ProjectThread]) { self.rest = rest.map { ThreadLook($0) }; look = self.rest.first ?? ThreadLook(topic: nil, style: .idle) }
    func art(_ width: Double) -> Art { rest.isEmpty ? Art.column(look, name, strong: strong, width: width) : Art.more(rest, width: width) }
  }

  /// The star, a line to each thread, and its circle to press.
  @MainActor
  static func tree(_ b: ProjectBoard, _ columns: [Column], _ act: GlassesActions) -> FlexBox {
    let w = 552 / Double(max(columns.count, 1))
    return FlexBox(direction: .column, spacing: 0) {
      for c in art(Art.wires(columns.map(\.look), height: 142)) { c }
      // Every column holds a picture of the same size and nothing else, so they come out equally wide and under their lines.
      FlexBox(direction: .row, spacing: 0) {
        for c in columns {
          FlexBox(direction: .column) { for a in art(c.art(w)) { a } }
            .flexGrow(1).flexShrink(1)
            .onTap { Task { @MainActor in if let p = c.press { act.project(p) } else { act.show(.projects(.threads(b.id))) } } }
        }
      }.alignSelf(.stretch)
    }.alignSelf(.stretch)
  }

  /// What Claude said last, the way it's read on a small screen.
  static func said(_ t: ProjectThread) -> String? { t.last.map { withoutLinks($0.text, pulls: t.pull == nil) }.flatMap { $0.isEmpty ? nil : $0 } }

  /// What it waits for, in a line.
  static func wants(_ t: ProjectThread) -> String { withoutLinks(t.stopped ?? (t.ask?.unsaid == true ? "It waits for you in the Claude app" : t.asks) ?? t.note, pulls: true) }

  /// What they'd do about it.
  static func verb(_ t: ProjectThread) -> String { t.state == .review ? "Look" : t.stopped != nil || t.ask == nil ? "Open" : t.ask?.tool != nil || t.ask?.late == true ? "See it" : "Answer" }

  @MainActor
  static func project(_ s: GlassesSnapshot, _ b: ProjectBoard, _ act: GlassesActions) -> FlexBox {
    let rest = b.resting, lead = ProjectSpot(b.id)
    let columns = b.branches().map { branch in
      switch branch { case .thread(let t): Column(b, t, strong: t.state == .needs); case .rest(let all): Column(rest: all) }
    }
    let says = said(b.lead), asks = b.waiting.first
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header(head(b.name, 30), trailing: s.projects?.offline == true ? "\(s.code?.label ?? "Mac") is asleep" : rest?.until.map { "Until \(ClaudeKit.clock($0, now: s.now))" } ?? b.tally, image: mark(for: .code))
      if columns.isEmpty {
        for a in art(Art.wires([], height: 134)) { a }
        Text("No threads yet", style: .heading)
      } else { tree(b, columns, act) }
      if let t = asks {
        listed(small(Art.icon(ThreadLook(t))), t.id == ProjectBoard.lead ? "\(head(b.name, 24)) asks" : t.title, s.hint ?? wants(t)) { act.project(.open(ProjectSpot(b.id, t.id))) }
      } else if !b.ideas.isEmpty {
        listed(Icon(name: .magicWand), b.ideas.count == 1 ? "1 suggested thread" : "\(b.ideas.count) suggested threads", b.ideas.map(\.title).joined(separator: ", ")) { act.show(.projects(.ideas(b.id))) }
      } else if rest != nil {
        Text(s.hint ?? "Your plan's limit. They go on by themselves.", style: .body)
      } else {
        Text(head(s.hint ?? says ?? b.status(now: s.now), 72), style: .body)
      }
      ButtonGroup(alignment: .start) {
        if let t = asks { press(verb(t), .open(ProjectSpot(b.id, t.id)), act, style: .primary, icon: .arrowRight).actionRole(.primary); press("Talk", .say(lead), act) }
        else { press("Talk", .say(lead), act, style: .primary, icon: .speechBubble).actionRole(.primary) }
        if s.fromBell { fromBell(b.lead, act) } else { show("Projects", .all, act, icon: .arrowLeft) }
        // "2 more" leads there too, and there's room for three.
        if !b.threads.isEmpty, asks == nil, !s.fromBell { show("Threads", .threads(b.id), act) }
      }
    }
  }

  @MainActor
  static func threads(_ s: GlassesSnapshot, _ b: ProjectBoard, _ act: GlassesActions) -> FlexBox {
    let pages = threadPages(b), at = min(s.page, pages - 1)
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header("\(head(b.name, 24)) · threads", trailing: pages > 1 ? "\(at + 1)/\(pages)" : b.tally, image: mark(for: .code))
      for t in b.sorted.dropFirst(at * 4).prefix(4) {
        listed(small(Art.icon(ThreadLook(t))), t.title, t.status(now: s.now)) { act.project(.open(ProjectSpot(b.id, t.id))) }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if at < pages - 1 { Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary) }
        else { press("Talk", .say(ProjectSpot(b.id)), act, style: .primary, icon: .speechBubble).actionRole(.primary) }
        show(head(b.name, 18), .one(b.id), act, icon: .arrowLeft)
      }
    }
  }

  /// One of its steps, or of what happens to a pull request.
  @MainActor
  static func line(_ state: PlanItem.State, _ text: String) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      Icon(name: state == .done ? .checkmark : state == .doing ? .twoArrowsClockwise : .arrowRight, style: state == .doing ? .filled : .outline)
      Text(head(text, 64), style: .body, color: state == .doing ? .primary : .secondary).flexShrink(1)
    }
  }

  /// The last one that's done, the one it's on, and what comes next.
  static func around(_ steps: [PlanItem], _ most: Int) -> [PlanItem] {
    let on = steps.firstIndex { $0.state == .doing } ?? steps.firstIndex { $0.state == .todo } ?? steps.count
    let from = max(0, min(on - 1, steps.count - most))
    return Array(steps[from..<min(from + most, steps.count)])
  }

  @MainActor
  static func thread(_ s: GlassesSnapshot, _ p: ProjectsPanel, _ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    let spot = ProjectSpot(b.id, t.id), look = ThreadLook(t), says = said(t), word = b.word(to: t.id, now: s.now)
    let steps = around(t.steps, word == nil && says == nil ? 3 : 2)
    let sub = switch t.state {
    case .needs: t.stopped != nil ? "It can't go on without you" : "It needs you"
    case .review: "Ready for review"
    case .working: t.steps.isEmpty ? "Working" : "\(t.stepsDone) of \(t.steps.count) steps done"
    case .landing: "Landing"
    case .finished: "Finished"
    case .resting, .idle, .done: t.status(now: s.now)
    }
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(head(b.name, 24), trailing: "\(t.onTheMac ? "On your Mac · " : "")\(at(t.at, s))", image: mark(for: .code))
      for a in art(Art.title(look, t.title, sub)) { a }
      switch t.state {
      case .needs:
        let why = withoutLinks(t.stopped ?? t.note, pulls: true)
        Text(head(why, why.count > 245 ? 205 : 245), style: .body)
        for c in note(why.count > 245 ? "Your iPhone shows the rest." : why.count > 170 ? nil : t.stopped == nil ? "You can answer it in the Claude app." : "Your iPhone opens it in the Claude app, if it takes more than a word.") { c }
      case .review:
        Text(head(says ?? t.note, 130), style: .body)
        if let pr = t.pull { pull(pr) }
      case .landing:
        line(.done, "You said yes")
        line(.doing, t.pull?.checks == .passed ? "Checks passed" : t.pull?.checks == .failed ? "A check failed, it's on it" : "Checks are running")
        line(.todo, "Then it merges")
      case .resting:
        Text("Your plan's limit. It goes on by itself\(t.until.map { " \(atClock($0, now: s.now))" } ?? " when your plan resets").", style: .body)
      case .working, .finished, .idle, .done:
        for st in steps where t.state == .working { line(st.state, st.now ?? st.text) }
        if let word, t.state == .working {
          listed(small(Art(width: 64, height: 64, [.star(x: 32, y: 32, size: 60)])), word.text, "From \(b.name), \(at(word.at, s))") { act.show(.projects(.one(b.id))) }
        } else if let says { Text(head(says, steps.isEmpty || t.state != .working ? 190 : 90), style: .body, color: t.state == .working ? .secondary : .primary) }
        else if t.state == .finished { Text("What it said is in the Claude app.", style: .body, color: .secondary) }
        else if steps.isEmpty { Text(head(t.note, 120), style: .body) }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        switch t.state {
        case .needs:
          if t.stopped != nil { press("Try again", .retry(spot), act, style: .primary, icon: .twoArrowsClockwise).actionRole(.primary) }
          else { press("Talk", .say(spot), act, style: .primary, icon: .speechBubble).actionRole(.primary) }
          if t.stopped != nil { press("Talk", .say(spot), act, icon: .speechBubble) }
        case .review:
          press("Talk", .say(spot), act, style: .primary, icon: .speechBubble).actionRole(.primary)
          if p.merging, t.pull?.canMerge == true { show("Merge", .merge(spot), act) }
        case .working:
          press("Need me?", .needMe(spot), act, style: .primary).actionRole(.primary)
          press("Talk", .say(spot), act)
          if !s.fromBell { press("Stop", .stop(spot), act) }
        case .landing, .resting, .finished, .idle, .done:
          press("Talk", .say(spot), act, style: .primary, icon: .speechBubble).actionRole(.primary)
        }
        if s.fromBell { fromBell(t, act) } else { show("Threads", .threads(b.id), act) }
      }
    }
  }

  /// The way on from something they opened from the bell. While it still needs them, that's "Later", which goes on to the next one when they're catching up.
  @MainActor
  static func fromBell(_ t: ProjectThread, _ act: GlassesActions) -> Button {
    t.state == .needs ? Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } } : back("Notifications", .notices, act)
  }

  @MainActor
  static func pull(_ p: ProjectThread.Pull) -> FlexBox {
    let files = p.files.map { $0 == 1 ? "1 file" : "\($0) files" }
    let checks: String? = switch p.checks { case .passed: "checks passed"; case .failed: "a check failed"; case .running: "checks are running"; case nil: nil }
    let line = [files, checks].compactMap { $0 }.joined(separator: ", ")
    return FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      Icon(name: p.checks == .failed ? .exclamationTriangle : p.checks == .running ? .twoArrowsClockwise : .checkmarkCircle)
      FlexBox(direction: .column, spacing: 0) {
        Text(line.isEmpty ? head(p.title, 30) : line.prefix(1).uppercased() + line.dropFirst(), style: .body)
        Text("Pull request \(p.number)\(p.draft ? ", a draft" : "")", style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(12).background(.card).alignSelf(.stretch)
  }

  /// A question, or a yes or no.
  @MainActor
  static func threadAsk(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    guard let a = t.ask else { return project(s, b, act) }
    let spot = ProjectSpot(b.id, t.id), who = spot.isLead ? b.name : "\(head(b.name, 16)) · \(head(t.title, 22))"
    if a.tool != nil { return threadApproval(s, b, t, a, act) }
    let pages = a.pages, at = min(s.page, pages.count - 1), page = pages[at], last = at == pages.count - 1
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
        small(Art.icon(ThreadLook(t)))
        Text(who, style: .meta, color: .secondary).flexGrow(1).flexShrink(1)
        Text(pages.count > 1 ? "\(at + 1) of \(pages.count)" : s.nth ?? self.at(a.at, s), style: .meta, color: .secondary)
      }.alignSelf(.stretch)
      if let q = page.question { Text(q, style: a.text.count > 80 || pages.count > 1 && page.options.isEmpty ? .body : .heading) }
      if a.unsaid { Text("Open it there to see what it needs.", style: .body, color: .secondary) } else if a.late, last {
        Text("It takes the answer in the Claude app now.", style: .body, color: .secondary)
      } else {
        for i in page.options {
          let o = a.options[i]
          FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
            Icon(name: .arrowRight, style: .outline)
            FlexBox(direction: .column, spacing: 0) {
              Text(o, style: .body)
              if page.notes, a.notes.indices.contains(i), !a.notes[i].isEmpty { Text(a.notes[i], style: .meta, color: .secondary) }
            }.flexGrow(1).flexShrink(1)
            if a.best == i { Text("Suggested", style: .meta, color: .secondary).flexShrink(0) }
          }
          .padding(12).background(.card).alignSelf(.stretch)
          .onTap { Task { @MainActor in act.project(.answer(spot, ask: a.id, o)) } }
        }
      }
      for c in note(s.hint ?? (!last || a.late ? nil : !page.options.isEmpty && !page.notes && a.notes.contains { !$0.isEmpty } ? "Your iPhone shows what follows from each." : a.options.count < 3 && !spot.isLead ? "\(b.name) hears your answer too." : nil)) { c }
      ButtonGroup(alignment: .start) {
        if !last {
          Button(label: page.options.isEmpty && !pages[at + 1].options.isEmpty ? "Choices" : "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          if !a.late { press("Say it", .say(spot), act, icon: .speechBubble) }
        } else if a.late { Button(label: "OK", iconName: .checkmark) { Task { @MainActor in act.later() } }.actionRole(.primary) }
        else { press("Say it", .say(spot), act, style: .primary, icon: .speechBubble).actionRole(.primary) }
        if !a.late { Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } } }
        if last { show(spot.isLead ? "Projects" : "Threads", spot.isLead ? .all : .threads(b.id), act) }
      }
    }
  }

  /// Everything the tool is given is on the card, a page at a time, and Allow is on the last one.
  @MainActor
  static func threadApproval(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ a: ProjectThread.Ask, _ act: GlassesActions) -> FlexBox {
    let spot = ProjectSpot(b.id, t.id), lang = codeLang(tool: a.tool), pages = approvalPages(a.detail, lang: lang), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    // What it wants is the biggest thing on the card, in plain words, and exactly what it would do comes below that.
    let look = ThreadLook(t), wants = t.asks ?? "Allow this step?", who = "“\(spot.isLead ? b.name : t.title)” asks you"
    // The big circle makes room for something longer to read.
    let long = (pages.first?.count ?? 0) > 4
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(head(b.name, 24), trailing: s.nth ?? self.at(a.at, s), image: mark(for: .code))
      if long {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          small(Art.icon(look))
          Text(head(wants, 64), style: .body).flexShrink(1)
        }
      } else {
        for p in art(Art.title(look, wants, who)) { p }
      }
      if pages.indices.contains(at) {
        codeCard(pages[at], label: toolName(a.tool), trailing: pages.count > 1 ? "\(at + 1) of \(pages.count)" : nil, shell: isShell(lang))
      }
      // What just happened doesn't take the place of what they should know about this one.
      let place = a.late ? "Answer this one in the Claude app on your phone." : nil
      Text([s.hint, missing(a.detail), place ?? (s.hint != nil ? nil : long ? head(who, 60) : "It goes on as soon as you answer.")].compactMap { $0 }.joined(separator: " "), style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        if !last { Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary) }
        else if a.late { Button(label: "OK", iconName: .checkmark) { Task { @MainActor in act.later() } }.actionRole(.primary) }
        else { press("Allow", .decide(spot, ask: a.id, allow: true), act, style: .primary, icon: .checkmark).actionRole(.primary) }
        if !a.late { press("Deny", .decide(spot, ask: a.id, allow: false), act, style: .outline, icon: .x) }
        if !a.late || !last { Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } } }
      }
    }
  }

  @MainActor
  static func merge(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    let spot = ProjectSpot(b.id, t.id)
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(head(b.name, 24), trailing: t.pull.map { "Pull request \($0.number)" }, image: mark(for: .code))
      for a in art(Art.title(ThreadLook(t), t.pull?.canMerge == true ? "Merge it?" : "Not yet", t.title)) { a }
      if let p = t.pull { pull(p) }
      let can = t.pull?.canMerge == true
      for c in note(s.hint ?? (can ? "The thread does the merging, and only when the checks pass." : t.pull?.checks == .failed ? "A check failed, so it can't go in yet." : "It can't go in anymore.")) { c }
      ButtonGroup(alignment: .start) {
        show(can ? "Not yet" : "OK", .thread(spot), act, style: .primary).actionRole(.primary)
        // Without an icon, which can take the place of the words. Nobody should have to guess this one.
        if can { press("Yes, merge", .merge(spot), act, style: .outline) }
      }
    }
  }

  @MainActor
  static func suggested(_ s: GlassesSnapshot, _ b: ProjectBoard, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header("\(head(b.name, 20)) suggests", trailing: b.ideas.count == 1 ? "1 thread" : "\(b.ideas.count) threads", image: mark(for: .code))
      for i in b.ideas.prefix(4) {
        listed(small(Art.icon(ThreadLook(topic: ThreadTopic.of(i.title), style: .working))), i.title, i.note.isEmpty ? nil : i.note) { act.project(.start(b.id, idea: i.title)) }
      }
      for c in note(s.hint ?? "Pinch one to start only that one.") { c }
      ButtonGroup(alignment: .start) {
        // The one that's lit starts nothing.
        press("Talk", .say(ProjectSpot(b.id)), act, style: .primary, icon: .speechBubble).actionRole(.primary)
        press(b.ideas.count == 1 ? "Start it" : b.ideas.count == 2 ? "Start both" : "Start all", .startAll(b.id), act)
        show("Not now", .one(b.id), act)
      }
    }
  }

  /// One thing at a time, with what comes after it.
  @MainActor
  static func catchUp(_ s: GlassesSnapshot, _ p: ProjectsPanel, _ act: GlassesActions) -> FlexBox {
    let all = p.boards.catchUp
    guard !all.isEmpty else { return projectList(s, p, act) }
    let n = min(s.page, all.count - 1), (b, t) = all[n], spot = ProjectSpot(b.id, t.id), next = all.dropFirst(n + 1).first
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("Catching up", trailing: "\(n + 1) of \(all.count)", image: mark(for: .code))
      for a in art(Art.title(ThreadLook(t), spot.isLead ? "\(b.name) needs you" : t.title, spot.isLead ? "The project itself" : "\(b.name) · \(t.why)")) { a }
      Text(head(withoutLinks(t.stopped ?? t.ask?.text ?? t.last?.text ?? t.note, pulls: t.state == .needs || t.pull == nil), 150), style: .body)
      for c in note(s.hint ?? next.map { "Next: \(head($0.thread.id == ProjectBoard.lead ? $0.board.name : $0.thread.title, 40))" } ?? "That's the last one.") { c }
      ButtonGroup(alignment: .start) {
        press(verb(t), .open(spot), act, style: .primary, icon: .arrowRight).actionRole(.primary)
        if next != nil { Button(label: "Next", style: .secondary) { Task { @MainActor in act.page(1) } } }
        show("Projects", .all, act, icon: .arrowLeft)
      }
    }
  }

  /// Up for two seconds, before the card. A pinch goes there right away.
  @MainActor
  static func moment(_ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    let spot = ProjectSpot(b.id, t.id), others = b.sorted.filter { $0.id != t.id && $0.state != .done }.map { ThreadLook($0) }
    return FlexBox(direction: .column, spacing: 10, crossAlignment: .center, padding: EdgeInsets(all: 24)) {
      for a in art(Art.moment(ThreadLook(t), others: others)) { a }
      for a in art(Art.headline(spot.isLead ? b.name : t.title, spot.isLead ? t.why : "\(b.name) · \(t.why)")) { a }
      ButtonGroup(alignment: .center) {
        press("See it", .open(spot), act, style: .primary, icon: .arrowRight).actionRole(.primary)
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }

  /// What they just said, and what became of it: new threads, told threads, or an answer.
  @MainActor
  static func toldIt(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ told: ToldPanel, _ act: GlassesActions) -> FlexBox {
    let spot = told.spot, name = spot.isLead ? b.name : t.title, answer = told.answer, says = answer?.says.map { withoutLinks($0, pulls: true) }
    let moved = (answer.map { $0.new + $0.told } ?? []).prefix(4)
    let quote = "“\(head(told.text, moved.isEmpty ? 90 : 40))”"
    let waits = told.sending ? "On its way…" : told.later ? "It's in the middle of something, and gets this as soon as it stops for a moment." : told.answers ? "It has your answer." : spot.isLead ? "It's working out who does this." : "It has your message."
    // One that never reports here can hear them, and only the Claude app has what it says.
    let there = t.silent && !told.sending ? " Its answer comes in the Claude app." : ""
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      header(spot.isLead ? head(name, 26) : "\(head(b.name, 16)) · \(head(name, 22))", trailing: at(told.at, s), image: mark(for: .code))
      if spot.isLead, !moved.isEmpty {
        tree(b, moved.map { Column(b, $0) }, act)
        Text(answer?.headline ?? "", style: .heading)
        if let says { Text(head(says, 60), style: .meta, color: .secondary) }
      } else {
        for a in art(Art.title(ThreadLook(t), told.needMe ? (t.state == .needs ? "It needs you" : "Nothing right now") : says != nil ? "Its answer" : told.sending ? "Sending it" : told.later ? "It hears you soon" : spot.isLead ? "It's on it" : "It heard you", quote)) { a }
        Text(head(says ?? (told.needMe && !told.sending ? "\(t.status(now: s.now)). \(t.silent ? "Its own words come in the Claude app." : told.later ? "Its own words come when it stops for a moment." : "Its own words come here.")" : waits + there), 240), style: .body, color: says == nil ? .secondary : .primary)
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        show("OK", spot.isLead ? .one(b.id) : .thread(spot), act, style: .primary, icon: .checkmark).actionRole(.primary)
        press("Talk", .say(spot), act, icon: .speechBubble)
        show("Threads", .threads(b.id), act)
      }
    }
  }

  @MainActor
  static func whichProject(_ s: GlassesSnapshot, _ p: ProjectsPanel, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header("Projects", image: mark(for: .code))
      Text("Which one?", style: .heading)
      for spot in p.choices.prefix(4) {
        if let b = p.board(spot.project), let t = b.thread(spot.thread) {
          listed(small(spot.isLead ? Art.tile(b) : Art.icon(ThreadLook(t))), spot.isLead ? b.name : t.title, spot.isLead ? b.status(now: s.now) : b.name) { act.project(.open(spot)) }
        }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
        show("Projects", .all, act, icon: .arrowLeft)
      }
    }
  }
}
