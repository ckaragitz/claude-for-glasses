import ClaudeKit
import MWDATDisplay
import UIKit

// Claude Projects, three steps deep: Home, a project, a thread. Each one looks the same: where they are on top, what's in it below,
// a white button that says who hears them, and Back as the last one, which goes up one step.
// Keep this file free of `import SwiftUI`, like GlassesScreens.swift.

enum ProjectView: Equatable, Sendable {
  /// Every project.
  case all
  /// One project, and its threads.
  case one(String)
  /// The ones where there's nothing to do. They share a row in their project.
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
    case .threads: "The finished threads of a project"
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

  /// The threads the project started or told something for it. There's room for three.
  var moved: [ProjectThread] { spot.isLead ? Array((answer.map { $0.new + $0.told } ?? []).prefix(3)) : [] }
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
  /// The one that's really up. What's gone, or has nothing on it anymore, makes room for the one it belongs to.
  static func onScreen(_ s: GlassesSnapshot) -> ProjectView? {
    guard let v = s.screen.projectView else { return nil }
    let p = s.projects ?? ProjectsPanel()
    guard let spot = v.spot else { return v == .catchUp && p.boards.catchUp.isEmpty ? .all : v }
    guard let b = p.board(spot.project), let t = b.thread(spot.thread) else { return .all }
    let plain: ProjectView = spot.isLead ? .one(b.id) : .thread(spot)
    return switch v {
    case .threads: b.quiet.isEmpty ? plain : v
    case .ideas: b.ideas.isEmpty ? plain : v
    case .ask: t.ask == nil ? plain : v
    case .thread: t.state == .needs && t.ask != nil ? .ask(spot) : plain
    case .told: p.told?.spot == spot ? v : plain
    case .one, .merge, .moment, .all, .catchUp, .which: v
    }
  }

  /// Home and the lists: what's on them changes with every job, project and session, and most of that isn't worth a new picture.
  static func isList(_ s: GlassesScreen) -> Bool { [.home, .more, .code, .agents].contains(s) }

  /// The job that's up, while it works and needs nothing.
  static func atWork(_ s: GlassesSnapshot) -> RunSummary? {
    switch s.screen {
    case .run(let id), .desktop(let id), .ideas(let id), .full(.some(let id)): s.run(id).flatMap { $0.detailed && $0.feed.isBusy && !$0.feed.needsYou ? $0 : nil }
    default: nil
    }
  }

  /// What can't wait on such a page: that it's a different one now (nothing new for a while, or its computer is gone), a note, the first step and the
  /// first list of what to do, and which buttons there are. The steps come with the clock, every ten seconds, or nobody gets to Stop.
  private static func page(of r: RunSummary, _ s: GlassesSnapshot) -> [String] {
    let feed = r.feed, state = r.state(at: s.now)
    switch s.screen {
    case .full: return [r.id, feed.answer, "\(can(r, s))"]
    case .ideas: return [r.id] + feed.ideas
    case .desktop:
      // One that's only watched has no Stop. With a single button there's no focus to lose, so its lines come as they are.
      let watching = row(r, s)?.watchOnly == true
      return [r.id, r.title, "\(watching)", watching ? "\(feed.log.count)" : "\(feed.log.isEmpty)"]
    default:
      // The note comes last, for `hasNews`.
      return [r.id, r.title, [.starting, .quiet, .lost].contains(state) ? "\(state)" : "",
              "\(feed.steps.isEmpty)\(feed.history.isEmpty)\(feed.plan.isEmpty)\(feed.log.isEmpty)", "\(needing(s, but: r.id))\(row(r, s)?.watchOnly == true)"]
        + (feed.worthSaying.map { [$0] } ?? [])
    }
  }

  /// Whether what's `visible` is worth a new picture. A note that's over isn't: it goes with the next one, and until then they can read it.
  static func hasNews(_ s: GlassesSnapshot, since drawn: [String]) -> Bool {
    let now = visible(s)
    if case .run = s.screen, atWork(s) != nil, drawn.count == now.count + 1, drawn.starts(with: now) { return false }
    return now != drawn
  }

  /// What a list shows of the jobs and sessions, without what they're doing right now.
  private static func jobs(_ s: GlassesSnapshot) -> [String] {
    func job(_ r: RunSummary) -> String {
      let on = r.feed.isBusy && !r.feed.needsYou && r.planned == nil && r.starting == nil
      return "\(r.id)\(r.title)\(r.fresh)" + (on ? "\(r.state(at: s.now) == .lost)" : inShort(r, s))
    }
    func page<T>(_ all: [[T]]) -> [T] { all.isEmpty ? [] : all[min(s.page, all.count - 1)] }
    let code = [tally(board(s)) ?? "", "\(s.code?.offline == true)"], agents = [tally(s.agentRuns) ?? ""], projects = s.projects?.boards ?? []
    switch s.screen {
    case .home: return ["\(projects.isEmpty)", "\(s.runs.filter { $0.feed.isBusy && $0.planned == nil }.count)"] + (going(s).map { [job($0)] } ?? []) + (projects.isEmpty ? code + agents : [])
    case .more: return code + agents + ["\(projects.count)", "\(homeRows(s).boards.count)"]
    case .agents: return agents + ["\(jobPages(s).count)"] + page(jobPages(s)).map(job)
    case .code: return code + ["\(boardPages(s).count)"] + page(boardPages(s)).map { "\($0.id)\($0.title)\($0.state)\($0.cut)\($0.queued)" + ($0.state == .needs ? $0.detail : "") }
    default: return []
    }
  }

  /// What a screen shows of the projects, Home and the lists of everything, and a job's page while it works. Nothing is drawn again while this stays
  /// the same: a new picture takes the focus away from what they're about to press, so what's on another page, or not on this screen at all, isn't in it.
  static func visible(_ s: GlassesSnapshot) -> [String] {
    if let r = atWork(s) { return page(of: r, s) }
    let boards = s.projects?.boards ?? []
    func all(_ t: ProjectThread?) -> [String] {
      guard let t else { return [] }
      return ["\(t.id)\(t.title)\(t.state)", "\(String(describing: t.ask))", "\(String(describing: t.pull))", t.stopped ?? "", "\(t.hears)"]
        + (t.state == .working ? [] : ["\(ThreadLook(t))", t.status(), t.last?.text ?? t.note])
    }
    // The step it's on is in `steps`.
    func row(_ t: ProjectThread) -> String { "\(t.id)\(t.title)\(t.state)" + (t.state == .working ? "" : t.status()) }
    func row(_ b: ProjectBoard) -> String { "\(b.id)\(b.name)\(b.inShort())\(b.dots(3))" }
    guard let v = onScreen(s) else { return jobs(s) + (s.screen == .home ? homeRows(s).boards.map(row) : []) }
    guard let spot = v.spot, let b = boards.first(where: { $0.id == spot.project }) else {
      switch v {
      case .catchUp:
        let waits = boards.catchUp, n = min(s.page, waits.count - 1), next = waits.dropFirst(n + 1).first
        return ["\(waits.count)", waits[n].board.name, "\(next?.board.name ?? "")\(next?.thread.title ?? "")"] + all(waits[n].thread)
      case .which: return (s.projects?.choices ?? []).compactMap { c in boards.first { $0.id == c.project }.map { b in c.isLead ? row(b) : b.thread(c.thread)?.title ?? "" } }
      default: return ["\(boards.count)"] + boards.dropFirst(min(s.page, (boards.count - 1) / 4) * 4).prefix(4).map(row)
      }
    }
    let told = s.projects?.told.flatMap { $0.spot == spot ? $0 : nil }
    switch v {
    case .ideas: return [b.name, "\(b.ideas)"]
    case .threads: return [b.name, "\(quietPages(b))"] + b.quiet.dropFirst(min(s.page, quietPages(b) - 1) * 4).prefix(4).map(row)
    case .one:
      let pages = rowPages(b).count
      return [b.name, pages > 1 ? "\(pages)" : "\(b.tally ?? "")\(String(describing: b.resting?.until))", words(b, now: s.now) ?? ""] + rows(b, s.page).map {
        switch $0 { case .thread(let t): row(t); case .ideas(let i): "\(i)"; case .quiet(let q): quietly(q) }
      }
    case .told where told?.answer != nil: return [b.name, told?.answer?.says ?? "", told?.answer?.headline ?? ""] + (told?.moved.map(row) ?? []) + (told?.moved.isEmpty == true ? all(b.thread(spot.thread)) : [])
    default: return [b.name, "\(told?.sending == true)\(told?.later == true)"] + all(b.thread(spot.thread)) + [b.word(to: spot.thread)?.text ?? ""]
    }
  }

  /// What everything on this screen that's at work is doing right now. There's something new every few seconds, so these wait for each other.
  static func steps(_ s: GlassesSnapshot) -> [String] {
    func page<T>(_ all: [[T]]) -> [T] { all.isEmpty ? [] : all[min(s.page, all.count - 1)] }
    func doing(_ r: RunSummary) -> String { r.detailed && r.planned == nil ? r.feed.doing : label(r) }
    switch s.screen {
    case .home: return going(s).map { [doing($0)] } ?? []
    case .agents: return page(jobPages(s)).filter(\.feed.isBusy).map(doing)
    case .code: return page(boardPages(s)).map(\.detail)
    default: break
    }
    let told = s.projects?.told?.moved ?? []
    func rowsOf(_ all: [ProjectThread]) -> [String] { all.filter { $0.state == .working }.map { $0.status() } }
    switch onScreen(s) {
    case .one(let p): return s.projects?.board(p).map { b in rowsOf(rows(b, s.page).compactMap { if case .thread(let t) = $0 { t } else { nil } }) } ?? []
    case .told where !told.isEmpty: return rowsOf(told)
    // On its own page there's more of it.
    case .thread(let spot), .told(let spot):
      guard let t = s.projects?.boards.thread(spot), t.state == .working else { return [] }
      return ["\(t.steps)", t.status(), t.last?.text ?? t.note]
    default: return []
    }
  }

  @MainActor
  static func projects(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let p = s.projects ?? ProjectsPanel(), v = onScreen(s) ?? .all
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
    case .threads: return quiet(s, b, act)
    case .ask: return threadAsk(s, b, t, act)
    case .merge: return merge(s, b, t, act)
    case .ideas: return suggested(s, b, act)
    case .moment: return moment(s, b, t, act)
    case .told: return p.told.map { toldIt(s, b, t, $0, act) } ?? project(s, b, act)
    default: return thread(s, p, b, t, act)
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

  @MainActor
  static func show(_ to: String, _ v: ProjectView, _ act: GlassesActions, style: ButtonStyle = .secondary, icon: IconName? = nil) -> Button {
    Button(label: to, style: style, iconName: icon) { Task { @MainActor in act.show(.projects(v)) } }
  }

  @MainActor
  static func press(_ label: String, _ p: ProjectPress, _ act: GlassesActions, style: ButtonStyle = .secondary, icon: IconName? = nil) -> Button {
    Button(label: label, style: style, iconName: icon) { Task { @MainActor in act.project(p) } }
  }

  /// Who hears them, on the white button. It's always the first one, and has the focus.
  @MainActor
  static func talk(_ to: String, _ p: ProjectPress? = nil, _ act: GlassesActions, first: Bool = true) -> Button {
    Button(label: to, style: first ? .primary : .secondary, iconName: first ? .speechBubble : nil) { Task { @MainActor in if let p { act.project(p) } else { act.listen(.command) } } }
  }
  /// By its name, where that fits. The buttons have to stay on one line, or the screen loses its top.
  @MainActor
  static func talk(to b: ProjectBoard, crowded: Bool = false, _ act: GlassesActions) -> Button {
    talk("Talk to \(b.name.count <= (crowded ? 10 : 20) ? b.name : crowded ? "project" : "the project")", .say(ProjectSpot(b.id)), act)
  }

  /// A place to go into. What needs them is in white, and everything else in gray.
  @MainActor
  static func listed(_ picture: any ViewComponent, _ title: String, _ sub: String?, needs: Bool = false, trailing: [any ViewComponent] = [], _ go: @escaping @Sendable @MainActor () -> Void) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      picture
      FlexBox(direction: .column, spacing: 0) {
        // On one line each, or the page gets too high and loses its top.
        Text(head(title, trailing.isEmpty ? 34 : 27), style: .body)
        if let sub { Text(head(sub, trailing.isEmpty ? 42 : 34), style: .meta, color: needs ? .primary : .secondary) }
      }.flexGrow(1).flexShrink(1)
      for t in trailing { t }
    }
    .padding(8).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in go() } }
  }

  @MainActor
  static func row(_ b: ProjectBoard, _ t: ProjectThread, _ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    listed(small(Art.icon(ThreadLook(t))), t.id == ProjectBoard.lead ? "The project itself" : t.title, t.status(now: s.now), needs: t.state == .needs) { act.project(.open(ProjectSpot(b.id, t.id))) }
  }

  /// Where they are, in big letters and with a picture of its own.
  @MainActor
  static func place(_ picture: any ViewComponent, _ name: String, _ s: GlassesSnapshot, trailing: String = "", bell: Bool = false, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      picture
      // There's no room for one more line, so what just happened takes the place of the name.
      if let hint = s.hint { Text(head(hint, bell ? 64 : 80), style: .meta).flexGrow(1).flexShrink(1) }
      else {
        Text(head(name, 20), style: .heading).flexGrow(1).flexShrink(1)
        // A long name takes the whole line. The rows say the same as what's next to it.
        if !trailing.isEmpty, name.count < 14 || trailing.count < 6 { Text(trailing, style: .meta, color: .secondary).flexShrink(0) }
      }
      if bell { bellButton(s.bell, tight: true, act) }
    }.alignSelf(.stretch)
  }

  /// When it was, in a way that stays true for as long as the screen is up.
  static func at(_ d: Date, _ s: GlassesSnapshot) -> String { s.now.timeIntervalSince(d) < 60 ? "Just now" : ClaudeKit.clock(d, now: s.now) }

  static func projectPages(_ p: ProjectsPanel) -> Int { max(1, (p.boards.count + 3) / 4) }

  /// What stands below the rows, where there's room for it: what the project said last.
  static func words(_ b: ProjectBoard, now: Date) -> String? {
    guard b.rows.count < 4 else { return nil }
    if let r = b.resting, b.waiting.isEmpty { return "Your plan's limit. \(b.threads.count == 1 ? "It goes" : "They go") on by \(b.threads.count == 1 ? "itself" : "themselves")\(r.until.map { " \(atClock($0, now: now))" } ?? "")." }
    return b.lead.state == .needs ? nil : said(b.lead)
  }
  static func rowPages(_ b: ProjectBoard) -> [[ProjectBoard.Row]] {
    let rows = b.rows
    return stride(from: 0, to: rows.count, by: 4).map { Array(rows[$0..<min($0 + 4, rows.count)]) }
  }
  /// The ones on this page.
  static func rows(_ b: ProjectBoard, _ page: Int) -> [ProjectBoard.Row] {
    let pages = rowPages(b)
    return pages.isEmpty ? [] : pages[min(page, pages.count - 1)]
  }
  /// Those that share a row.
  static func quietly(_ q: [ProjectThread]) -> String { "\(q.count) \(q.contains { $0.state == .idle } ? "quiet" : "finished") threads" }
  static func quietPages(_ b: ProjectBoard) -> Int { max(1, (b.quiet.count + 3) / 4) }

  // MARK: Screens

  /// All of them. Home has the first ones, so this is only for someone with many.
  @MainActor
  static func projectList(_ s: GlassesSnapshot, _ p: ProjectsPanel, _ act: GlassesActions) -> FlexBox {
    let pages = projectPages(p), at = min(s.page, pages - 1)
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      place(mark(mark(for: .code)), "Projects", s, trailing: pages > 1 ? "\(at + 1)/\(pages)" : "", act)
      if p.boards.isEmpty {
        Text("None yet. They show up here as soon as one of their threads does something. Your iPhone shows how to connect them.", style: .body, color: .secondary)
      }
      for b in p.boards.dropFirst(at * 4).prefix(4) { project(b, s, act) }
      ButtonGroup(alignment: .start) {
        talk("Talk to Claude", nil, act).actionRole(.primary)
        if at < pages - 1 { Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } } }
        back(above(.all, s), act)
      }
    }
  }

  /// A project in a list, with a dot for each of its threads.
  @MainActor
  static func project(_ b: ProjectBoard, _ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let off = s.projects?.offline == true
    return listed(small(Art.tile(b)), b.name, off ? "\(s.code?.label ?? "Your computer") is asleep" : b.inShort(now: s.now), trailing: off ? [] : [dots(b.dots(3))]) { act.show(.projects(.one(b.id))) }
  }

  /// What Claude said last, the way it's read on a small screen.
  static func said(_ t: ProjectThread) -> String? { t.last.map { withoutLinks($0.text, pulls: t.pull == nil) }.flatMap { $0.isEmpty ? nil : $0 } }

  /// What it waits for, in a line.
  static func wants(_ t: ProjectThread) -> String { withoutLinks(t.stopped ?? (t.ask?.unsaid == true ? "It waits for you in the Claude app" : t.asks) ?? t.note, pulls: true) }

  /// What they'd do about it.
  static func verb(_ t: ProjectThread) -> String { t.state == .review ? "Look" : t.stopped != nil || t.ask == nil ? "Open" : t.ask?.tool != nil || t.ask?.late == true ? "See it" : "Answer" }

  /// Its threads, each with what it's doing in plain words.
  @MainActor
  static func project(_ s: GlassesSnapshot, _ b: ProjectBoard, _ act: GlassesActions) -> FlexBox {
    let pages = rowPages(b), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    let tally = s.projects?.offline == true ? "\(s.code?.label ?? "Mac") is asleep" : b.resting?.until.map { "Until \(ClaudeKit.clock($0, now: s.now))" } ?? b.tally ?? (b.threads.isEmpty ? "" : "Nothing needs you")
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      place(small(Art.tile(b)), b.name, s, trailing: pages.count > 1 ? "\(at + 1)/\(pages.count)" : tally, act)
      if b.threads.isEmpty { Text("No threads yet. Say what you want done, and it starts them.", style: .body, color: .secondary) }
      for r in rows(b, at) {
        switch r {
        case .thread(let t): row(b, t, s, act)
        case .ideas(let i): listed(Icon(name: .magicWand), i.count == 1 ? "1 suggested thread" : "\(i.count) suggested threads", i.map(\.title).joined(separator: ", ")) { act.show(.projects(.ideas(b.id))) }
        case .quiet(let q): listed(small(Art.icon(ThreadLook(topic: ThreadTopic.of(q[0].title), style: .idle))), quietly(q), "Nothing to do there") { act.show(.projects(.threads(b.id))) }
        }
      }
      if let w = words(b, now: s.now) { Text(head(w, 72), style: .body, color: .secondary) }
      ButtonGroup(alignment: .start) {
        talk(to: b, crowded: !last, act).actionRole(.primary)
        if !last { Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } } }
        back(s.fromBell ? .notices : .home, act)
      }
    }
  }

  /// The ones that share a row in their project.
  @MainActor
  static func quiet(_ s: GlassesSnapshot, _ b: ProjectBoard, _ act: GlassesActions) -> FlexBox {
    let pages = quietPages(b), at = min(s.page, pages - 1)
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header(s.hint.map { head($0, 44) } ?? "In \(head(b.name, 20))", trailing: s.hint != nil ? nil : pages > 1 ? "\(at + 1)/\(pages)" : "Nothing to do there", image: ArtPicture.image(Art.tile(b)))
      for t in b.quiet.dropFirst(at * 4).prefix(4) { row(b, t, s, act) }
      ButtonGroup(alignment: .start) {
        talk(to: b, crowded: at < pages - 1, act).actionRole(.primary)
        if at < pages - 1 { Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } } }
        back(.projects(.one(b.id)), act)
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
    let spot = ProjectSpot(b.id, t.id), says = said(t), word = b.word(to: t.id, now: s.now)
    let steps = around(t.steps, word == nil ? 3 : 2)
    let sub = switch t.state {
    case .needs: t.stopped != nil ? "It can't go on without you" : "It needs you"
    case .review: t.pull == nil ? "Ready for review" : "Finished"
    case .working: t.steps.isEmpty ? "Working" : "Working, step \(min(t.stepsDone + 1, t.steps.count)) of \(t.steps.count)"
    case .landing: "Merging"
    case .resting, .finished, .idle, .done: t.status(now: s.now)
    }
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      inside(b, t.onTheMac ? "On your Mac · \(at(t.at, s))" : at(t.at, s))
      for a in art(Art.title(ThreadLook(t), t.title, sub)) { a }
      switch t.state {
      case .needs:
        let why = withoutLinks(t.stopped ?? t.note, pulls: true)
        Text(head(why, why.count > 245 ? 205 : 245), style: .body)
        for c in note(why.count > 245 ? "Your iPhone shows the rest." : why.count > 170 ? nil : t.stopped == nil ? "You can answer it in the Claude app." : "Your iPhone opens it in the Claude app, if it takes more than a word.") { c }
      case .review:
        Text(head(says ?? t.note, 130), style: .body)
        if let pr = t.pull { Text(pull(pr), style: .meta, color: .secondary) }
      case .landing:
        line(.done, "You said yes")
        line(.doing, t.pull?.checks == .passed ? "Checks passed" : t.pull?.checks == .failed ? "A check failed, it's on it" : "Checks are running")
        line(.todo, "Then it merges")
      case .resting:
        Text("Your plan's limit. It goes on by itself\(t.until.map { " \(atClock($0, now: s.now))" } ?? " when your plan resets").", style: .body)
      case .working where !steps.isEmpty:
        for st in steps { line(st.state, st.now ?? st.text) }
        if let word { Text(head("\(b.name) told it: “\(plainInline(word.text))”", 84), style: .meta, color: .secondary) }
      case .working, .finished, .idle, .done:
        if let says { Text(head(says, 190), style: .body) }
        else if t.state == .finished { Text("What it said is in the Claude app.", style: .body, color: .secondary) }
        else { Text(head(t.note, 120), style: .body) }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if t.stopped != nil { press("Try again", .retry(spot), act, style: .primary, icon: .twoArrowsClockwise).actionRole(.primary); talk("Talk to it", .say(spot), act, first: false) }
        else { talk("Talk to this thread", .say(spot), act).actionRole(.primary) }
        if t.state == .review, p.merging, t.pull?.canMerge == true { show("Merge", .merge(spot), act) }
        leave(s, s.fromBell ? t.state == .needs ? nil : .notices : above(.thread(spot), s), act)
      }
    }
  }

  /// Which project it's in, above everything about a thread.
  @MainActor
  static func inside(_ b: ProjectBoard, _ trailing: String?) -> FlexBox { header("In \(head(b.name, 24))", trailing: trailing, image: ArtPicture.image(Art.tile(b))) }

  /// One step up from any of these, for the button and for the gesture.
  static func above(_ v: ProjectView, _ s: GlassesSnapshot) -> GlassesScreen {
    switch v {
    case .all: homeRows(s).boards.count < (s.projects?.boards.count ?? 0) ? .more : .home
    case .one, .catchUp, .which: .home
    case .threads(let p), .ideas(let p): .projects(.one(p))
    case .thread(let t), .ask(let t), .moment(let t): .projects(s.projects?.board(t.project)?.quiet.contains { $0.id == t.thread } == true ? .threads(t.project) : .one(t.project))
    case .merge(let t): .projects(.thread(t))
    case .told(let t): .projects(t.isLead ? .one(t.project) : .thread(t))
    }
  }

  /// The last button. Nil is a card, which goes back to what it interrupted and waits on the bell. While they catch up, that's the next one.
  @MainActor
  static func leave(_ s: GlassesSnapshot, _ to: GlassesScreen?, _ act: GlassesActions) -> Button {
    if let to { return back(to, act) }
    return s.goesOn ? Button(label: "Next", style: .secondary) { Task { @MainActor in act.later() } }
      : Button(label: "Back", style: .secondary) { Task { @MainActor in act.later() } }
  }

  /// "Pull request 48: 4 files, checks passed".
  static func pull(_ p: ProjectThread.Pull) -> String {
    let files = p.files.map { $0 == 1 ? "1 file" : "\($0) files" }
    let checks: String? = switch p.checks { case .passed: "checks passed"; case .failed: "a check failed"; case .running: "checks are running"; case nil: nil }
    let more = [p.draft ? "a draft" : nil, files, checks].compactMap { $0 }.joined(separator: ", ")
    return "Pull request \(p.number)\(more.isEmpty ? "" : ": \(more)")"
  }

  /// A question, or a yes or no.
  @MainActor
  static func threadAsk(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    guard let a = t.ask else { return project(s, b, act) }
    let spot = ProjectSpot(b.id, t.id), who = spot.isLead ? "\(b.name) asks you" : "\(head(b.name, 16)) · \(head(t.title, 20))"
    if a.tool != nil { return threadApproval(s, b, t, a, act) }
    let pages = a.pages, at = min(s.page, pages.count - 1), page = pages[at], last = at == pages.count - 1
    // With a hint there's less room, so then it's the small one too.
    let roomy = a.isShort && s.hint == nil
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      if roomy {
        inside(b, s.nth ?? self.at(a.at, s))
        for p in art(Art.title(ThreadLook(t), spot.isLead ? b.name : t.title, "Asks you")) { p }
      } else {
        // A long one needs the room of the big picture.
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          small(Art.icon(ThreadLook(t)))
          Text(who, style: .meta, color: .secondary).flexGrow(1).flexShrink(1)
          Text(pages.count > 1 ? "\(at + 1) of \(pages.count)" : s.nth ?? self.at(a.at, s), style: .meta, color: .secondary).flexShrink(0)
        }.alignSelf(.stretch)
      }
      if let q = page.question { Text(q, style: roomy || a.text.count > 80 || pages.count > 1 && page.options.isEmpty ? .body : .heading) }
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
      for c in note(s.hint ?? (!last || a.late ? nil : !page.options.isEmpty && !page.notes && a.notes.contains { !$0.isEmpty } ? "Your iPhone shows what follows from each." : nil)) { c }
      ButtonGroup(alignment: .start) {
        if !last {
          Button(label: page.options.isEmpty && !pages[at + 1].options.isEmpty ? "Choices" : "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          if !a.late { talk("Say it", .say(spot), act, first: false) }
        } else if !a.late { talk("Say your answer", .say(spot), act).actionRole(.primary) }
        if last, a.late { leave(s, nil, act).actionRole(.primary) } else { leave(s, nil, act) }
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
      inside(b, s.nth ?? self.at(a.at, s))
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
        else if !a.late { press("Allow", .decide(spot, ask: a.id, allow: true), act, style: .primary, icon: .checkmark).actionRole(.primary) }
        if !a.late { press("Deny", .decide(spot, ask: a.id, allow: false), act, style: .outline) }
        if last, a.late { leave(s, nil, act).actionRole(.primary) } else { leave(s, nil, act) }
      }
    }
  }

  @MainActor
  static func merge(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    let spot = ProjectSpot(b.id, t.id)
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      inside(b, nil)
      for a in art(Art.title(ThreadLook(t), t.pull?.canMerge == true ? "Merge it?" : "Not yet", t.title)) { a }
      if let p = t.pull { Text(pull(p), style: .body) }
      let can = t.pull?.canMerge == true
      for c in note(s.hint ?? (can ? "The thread does the merging, and only when the checks pass." : t.pull?.checks == .failed ? "A check failed, so it can't go in yet." : "It can't go in anymore.")) { c }
      ButtonGroup(alignment: .start) {
        show(can ? "Not yet" : "Back", .thread(spot), act, style: .primary).actionRole(.primary)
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
        talk(to: b, crowded: true, act).actionRole(.primary)
        press(b.ideas.count == 1 ? "Start it" : b.ideas.count == 2 ? "Start both" : "Start all", .startAll(b.id), act)
        back(.projects(.one(b.id)), act)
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
      for a in art(Art.title(ThreadLook(t), spot.isLead ? "\(b.name) needs you" : t.title, spot.isLead ? "The project itself" : "In \(b.name), \(t.why)")) { a }
      Text(head(withoutLinks(t.stopped ?? t.ask?.text ?? t.last?.text ?? t.note, pulls: t.state == .needs || t.pull == nil), 150), style: .body)
      for c in note(s.hint ?? next.map { "Next: \(head($0.thread.id == ProjectBoard.lead ? $0.board.name : $0.thread.title, 40))" } ?? "That's the last one.") { c }
      ButtonGroup(alignment: .start) {
        press(verb(t), .open(spot), act, style: .primary, icon: .arrowRight).actionRole(.primary)
        if next != nil { Button(label: "Next", style: .secondary) { Task { @MainActor in act.page(1) } } }
        back(.home, act)
      }
    }
  }

  /// Up for two seconds, before the card. A pinch goes there right away.
  @MainActor
  static func moment(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ act: GlassesActions) -> FlexBox {
    let spot = ProjectSpot(b.id, t.id), others = b.sorted.filter { $0.id != t.id && $0.state != .done }.map { ThreadLook($0) }
    return FlexBox(direction: .column, spacing: 10, crossAlignment: .center, padding: EdgeInsets(all: 24)) {
      for a in art(Art.moment(ThreadLook(t), others: others)) { a }
      for a in art(Art.headline(spot.isLead ? b.name : t.title, spot.isLead ? t.why : "\(b.name) · \(t.why)")) { a }
      ButtonGroup(alignment: .center) {
        press("See it", .open(spot), act, style: .primary, icon: .arrowRight).actionRole(.primary)
        leave(s, nil, act)
      }
    }
  }

  /// What they just said, and what became of it: new threads, told threads, or an answer.
  @MainActor
  static func toldIt(_ s: GlassesSnapshot, _ b: ProjectBoard, _ t: ProjectThread, _ told: ToldPanel, _ act: GlassesActions) -> FlexBox {
    let spot = told.spot, name = spot.isLead ? b.name : t.title, answer = told.answer, says = answer?.says.map { withoutLinks($0, pulls: true) }
    let moved = told.moved
    let quote = "“\(head(told.text, moved.isEmpty ? 90 : 40))”"
    let waits = told.sending ? "On its way…" : told.later ? "It's in the middle of something, and gets this as soon as it stops for a moment." : told.answers ? "It has your answer." : spot.isLead ? "It's working out who does this." : "It has your message."
    // One that never reports here can hear them, and only the Claude app has what it says.
    let there = t.silent && !told.sending ? " Its answer comes in the Claude app." : ""
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      if spot.isLead { header(head(name, 26), trailing: at(told.at, s), image: ArtPicture.image(Art.tile(b))) } else { inside(b, "\(head(name, 22)) · \(at(told.at, s))") }
      if spot.isLead, !moved.isEmpty {
        Text(answer?.headline ?? "", style: .heading)
        for m in moved { row(b, m, s, act) }
        if let says { Text(head(says, moved.count < 3 ? 90 : 42), style: .meta, color: .secondary) }
      } else {
        for a in art(Art.title(ThreadLook(t), told.needMe ? (t.state == .needs ? "It needs you" : "Nothing right now") : says != nil ? "Its answer" : told.sending ? "Sending it" : told.later ? "It hears you soon" : spot.isLead ? "It's on it" : "It heard you", quote)) { a }
        Text(head(says ?? (told.needMe && !told.sending ? "\(t.status(now: s.now)). \(t.silent ? "Its own words come in the Claude app." : told.later ? "Its own words come when it stops for a moment." : "Its own words come here.")" : waits + there), 240), style: .body, color: says == nil ? .secondary : .primary)
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        (spot.isLead ? talk(to: b, act) : talk("Talk to this thread", .say(spot), act)).actionRole(.primary)
        back(above(.told(spot), s), act)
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
          listed(small(spot.isLead ? Art.tile(b) : Art.icon(ThreadLook(t))), spot.isLead ? b.name : t.title, spot.isLead ? b.inShort(now: s.now) : "In \(b.name)") { act.project(.open(spot)) }
        }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        talk("Say it", nil, act).actionRole(.primary)
        back(.home, act)
      }
    }
  }
}
