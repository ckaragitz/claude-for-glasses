import ClaudeKit
import MWDATDisplay
import UIKit

// A task on its way to a plan: a couple of questions, the plan, and where it runs. Nothing starts before they say so.
// Keep this file free of `import SwiftUI`, like GlassesScreens.swift.

/// Everything about one task that isn't running yet.
struct PlanPanel: Equatable, Sendable {
  var task: PlannedTask
  /// Where it can run right now, the likeliest first.
  var spots: [Spot] = []
  /// Why there's no choice.
  var only: String? = nil
  /// What Claude is reading for the plan.
  var doing: String? = nil
  /// When it began thinking about this.
  var since: Date? = nil
  /// The name of the computer it waits for.
  var waitsFor: String? = nil
}

/// What they can press on it. A yes carries the plan it was drawn with, so it can't count for a newer one.
enum PlanPress: Equatable, Sendable {
  case answer(String, to: String)
  case skip
  case go(Spot, turn: Int)
  case say, retry, later, drop
}

extension RunSummary {
  /// On the lists next to what's running, from the moment they said it.
  static func planned(_ p: PlanPanel) -> RunSummary {
    let t = p.task
    var f = Feed(phase: t.needsYou || p.waits ? .waiting : .thinking, phaseLabel: p.label)
    if let q = t.question { f.question = Question(id: "\(t.id)/\(t.turn)", text: q.asked.text, options: q.asked.options) }
    else if t.stage == .ready { f.question = Question(id: "\(t.id)/\(t.turn)", text: p.label, options: []) }
    var mode = Mode.code
    if case .job(let h) = t.kind { mode = h == .agent ? .agents : .assistant }
    return RunSummary(id: t.id, title: t.project.map { "\($0): \(t.title)" } ?? t.title, feed: f, mode: mode, asked: t.title, handed: t.handed, planned: p)
  }
}

extension PlanPanel {
  /// It waits for their computer, and there's nothing for them to do.
  var waits: Bool { task.stage == .queued || task.isParked }
  /// Where it stands, for a list.
  var label: String {
    switch task.stage {
    case _ where waits: task.isParked ? "Waiting for \(waitsFor ?? "your Mac")" : "Queued for \(waitsFor ?? "your Mac")"
    case .thinking: "Working out what to ask"
    case .asking: "Has a question"
    case .planning: task.plan == nil ? "Writing the plan" : "Changing the plan"
    case .ready: task.plan == nil || task.problem != nil ? "Needs a look" : "The plan is ready"
    case .starting, .queued: "Starting"
    }
  }
}

extension GlassesScreens {
  @MainActor
  static func plan(_ s: GlassesSnapshot, _ r: RunSummary, _ p: PlanPanel, _ act: GlassesActions) -> FlexBox {
    if p.waits { return queued(s, r, p, act) }
    switch p.task.stage {
    case .thinking, .planning: return planning(s, r, p, act)
    case .asking: return asking(s, r, p, act)
    case .ready: return planCard(s, r, p, act)
    case .starting, .queued: return gotIt(title: p.task.title, project: p.task.project, since: nil, mode: r.mode, s, act) { act.stopSending() }
    }
  }

  /// Claude is working on the questions or the plan. They can leave: it comes up again when it's their turn.
  @MainActor
  static func planning(_ s: GlassesSnapshot, _ r: RunSummary, _ p: PlanPanel, _ act: GlassesActions) -> FlexBox {
    let t = p.task, asks = t.stage == .thinking
    let reads = !asks && t.kind == .code && t.project != nil
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header(asks ? "Before we start" : t.plan == nil ? "Planning" : "Changing the plan", trailing: p.since.map { stopwatch(s.now.timeIntervalSince($0)) }, image: mark(for: r.mode, s.tick))
      Text(head(t.title, 80), style: .heading)
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        if reads { Icon(name: .eye, style: .outline) } else { mark(bursts[s.tick % bursts.count]) }
        FlexBox(direction: .column, spacing: 2) {
          Text(asks ? "Working out what to ask" : head(p.doing ?? (reads ? "Reading \(t.project ?? "the project")" : "Writing the plan"), 44), style: .body)
          Text(asks ? "A question or two, then a plan" : reads ? "Only looking. Nothing changes" : "Nothing starts until you say so", style: .meta, color: .secondary)
        }.flexShrink(1)
      }
      .padding(14).background(.card).alignSelf(.stretch)
      for c in note(s.hint ?? (asks ? nil : "You can leave this screen. The plan comes up when it's ready.")) { c }
      ButtonGroup(alignment: .start) {
        back("Home", .home, act).actionRole(.primary)
        if asks { Button(label: "Skip questions", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.plan(t.id, .skip) } } }
        Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.plan(t.id, .drop) } }
      }
    }
  }

  @MainActor
  static func asking(_ s: GlassesSnapshot, _ r: RunSummary, _ p: PlanPanel, _ act: GlassesActions) -> FlexBox {
    let t = p.task
    guard let (q, n) = t.question else { return planning(s, r, p, act) }
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      header(t.asked.count > 1 ? "Question \(n) of \(t.asked.count)" : "One question", trailing: head(t.title, 26), image: mark(for: r.mode))
      Text(head(q.text, 120), style: q.text.count <= 80 ? .heading : .body)
      for o in q.options.prefix(4) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: .arrowRight, style: .outline)
          Text(head(o, 34), style: .body).flexShrink(1)
        }
        .padding(12).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.plan(t.id, .answer(o, to: q.text)) } }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.plan(t.id, .say) } }.actionRole(.primary)
        Button(label: "Skip", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.plan(t.id, .answer("", to: q.text)) } }
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.plan(t.id, .later) } }
      }
    }
  }

  /// The plan, and where it can run. This is the only place a task starts from.
  @MainActor
  static func planCard(_ s: GlassesSnapshot, _ r: RunSummary, _ p: PlanPanel, _ act: GlassesActions) -> FlexBox {
    let t = p.task, steps = t.plan?.steps ?? []
    let fit = planPages(p, large: s.largeText), pages = fit.steps, at = min(s.page, pages.count - 1), last = at == pages.count - 1
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header(t.plan == nil ? "No plan yet" : pages.count > 1 ? "The plan · \(at + 1)/\(pages.count)" : "The plan", trailing: t.project, image: mark(for: r.mode))
      // A hint takes its place, so that nothing is pushed off the display.
      if s.hint == nil || steps.isEmpty { Text(at == 0 && !steps.isEmpty ? planTitle(t) : head(t.title, 24), style: .heading) }
      if steps.isEmpty { Text("“\(head(t.words, 72))”", style: .body, color: .secondary) }
      for n in pages[at] {
        FlexBox(direction: .row, spacing: 10) {
          Text("\(n + 1).", style: .body, color: .secondary).flexShrink(0)
          Text(steps[n], style: s.largeText ? .heading : .body).flexShrink(1)
        }
      }
      if last {
        if fit.result, let result = t.plan?.result { Text("You get: \(result)", style: .meta, color: .secondary) }
        if let problem = t.problem { warning(head(problem, 120)) } else if let worth = t.plan?.worthKnowing { Text(worth, style: .meta, color: .secondary) }
        if fit.brief { placeInOneLine(p) } else { place(p) }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if !last {
          Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          change(t, act)
        } else {
          if t.plan == nil {
            Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.plan(t.id, .retry) } }.actionRole(.primary)
            // Their call, even without one.
            if let first = p.spots.first { Button(label: first.kind == .queue ? "Queue it" : "Start anyway", style: .secondary) { Task { @MainActor in act.plan(t.id, .go(first, turn: t.turn)) } } }
          } else if let first = p.spots.first {
            go(first, t, act).actionRole(.primary)
            change(t, act)
            if p.spots.count > 1 { go(p.spots[1], t, act, alone: false) }
          } else { change(t, act).actionRole(.primary) }
        }
        Button(label: "Later", style: .outline) { Task { @MainActor in act.plan(t.id, .later) } }
      }
    }
  }

  @MainActor
  private static func change(_ t: PlannedTask, _ act: GlassesActions) -> Button {
    Button(label: "Change", style: .secondary) { Task { @MainActor in act.plan(t.id, .say) } }
  }

  static func goLabel(_ spot: Spot, alone: Bool) -> String {
    switch spot.kind {
    case .queue: "Queue it"
    case .cloud: alone ? "Go ahead" : "Cloud"
    case .computer: alone ? "Go ahead" : "On \(head(spot.name, 12))"
    }
  }

  /// `alone` is the one that's meant when they just say yes. The other says where.
  @MainActor
  private static func go(_ spot: Spot, _ t: PlannedTask, _ act: GlassesActions, alone: Bool = true) -> Button {
    Button(label: goLabel(spot, alone: alone), style: alone ? .primary : .secondary) { Task { @MainActor in act.plan(t.id, .go(spot, turn: t.turn)) } }
  }

  /// Where it runs when they say yes, and what's good to know about that.
  static func whereItRuns(_ p: PlanPanel) -> (String, String) {
    guard let first = p.spots.first else { return ("Nowhere to run this", "Connect your Mac or add an API key on your iPhone") }
    return switch first.kind {
    case .queue: ("\(first.name) is offline", p.only ?? (p.spots.count == 1 ? "It can wait until it's back" : "Queue it until it's back, or use the cloud now"))
    case .computer: ("Runs on \(first.name)", first.detail)
    case .cloud: ("Runs in the cloud", first.detail)
    }
  }

  @MainActor
  private static func placeInOneLine(_ p: PlanPanel) -> FlexBox {
    FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
      mark(p.spots.first?.kind == .cloud ? cloud : computer)
      Text(whereItRuns(p).0, style: .body).flexShrink(1)
    }
  }

  @MainActor
  private static func place(_ p: PlanPanel) -> FlexBox {
    let first = p.spots.first, lines = whereItRuns(p)
    return FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      if first?.kind == .computer { mark(computer) } else if first?.kind == .cloud { mark(cloud) } else { Icon(name: .exclamationTriangle) }
      FlexBox(direction: .column, spacing: 0) {
        Text(lines.0, style: .body)
        Text(lines.1, style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(10).background(.card).alignSelf(.stretch)
  }

  /// How a plan is spread over pages.
  struct PlanPages: Equatable {
    /// Which steps are on which page.
    var steps: [[Int]] = [[]]
    /// Whether what they get fits too.
    var result = false
    /// Where it runs gets one line, so that everything is on one page.
    var brief = false
  }

  /// As many steps as fit above where it runs and the buttons. The display is 600 high and grows upwards, so what doesn't fit is cut off
  /// at the top, title first. This counts what's drawn, in the sizes of Meta's display: 36 for a line of a step, 48 for one of a heading,
  /// 28 for one of small print, 8 between things, and 192 for the header, the buttons and the margins.
  static func planPages(_ p: PlanPanel, large: Bool) -> PlanPages {
    func lines(_ s: String, _ wide: Int) -> Int {
      s.split(separator: " ").reduce((1, 0)) { $0.1 + $1.count > wide ? ($0.0 + 1, $1.count + 1) : ($0.0, $0.1 + $1.count + 1) }.0
    }
    func small(_ s: String?) -> Int { s.map { 8 + 28 * lines($0, 48) } ?? 0 }
    let t = p.task, steps = t.plan?.steps ?? []
    guard !steps.isEmpty else { return PlanPages() }
    let later = 600 - 192 - 48, first = later - 48 * (lines(planTitle(t), 26) - 1)
    let worth = t.problem.map { 8 + 36 * lines(head($0, 120), 34) } ?? small(t.plan?.worthKnowing)
    let place = 8 + 20 + 36 + 28 * lines(whereItRuns(p).1, 42)
    let high = steps.map { 8 + (large ? 48 * lines($0, 24) : 36 * lines($0, 37)) }, all = high.reduce(0, +) + worth
    let result = t.problem == nil ? small(t.plan?.result.map { "You get: \($0)" }) : 0
    if all + place + result <= first { return PlanPages(steps: [Array(steps.indices)], result: result > 0) }
    if all + place <= first { return PlanPages(steps: [Array(steps.indices)]) }
    // Being offline takes explaining. "Runs on My Mac" doesn't.
    if let spot = p.spots.first, spot.kind != .queue, all + 44 <= first { return PlanPages(steps: [Array(steps.indices)], brief: true) }
    var pages: [[Int]] = [[]], left = first
    for n in steps.indices {
      if high[n] > left, pages[pages.count - 1].isEmpty == false { pages.append([]); left = later }
      pages[pages.count - 1].append(n)
      left -= high[n]
    }
    // What's under the steps goes on the last page, with a step above it if that fits.
    if pages.count == 1 || left < worth + place {
      left = later
      if let end = pages[pages.count - 1].last, high[end] + worth + place <= later {
        pages[pages.count - 1].removeLast()
        pages = pages.filter { !$0.isEmpty } + [[end]]
        left -= high[end]
      } else { pages.append([]) }
    }
    return PlanPages(steps: pages, result: result > 0 && worth + place + result <= left)
  }

  private static func planTitle(_ t: PlannedTask) -> String { head(t.title, 54) }

  /// They said yes, or nobody could think about it yet. Either way it waits for their computer.
  @MainActor
  static func queued(_ s: GlassesSnapshot, _ r: RunSummary, _ p: PlanPanel, _ act: GlassesActions) -> FlexBox {
    let t = p.task, mac = p.waitsFor ?? "your Mac", parked = t.isParked
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(parked ? "Waiting" : "Queued", trailing: t.project, image: mark(for: r.mode))
      Text(head(t.title, 80), style: .heading)
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(computer)
        FlexBox(direction: .column, spacing: 2) {
          Text("\(mac.prefix(1).uppercased() + mac.dropFirst()) is offline", style: .body)
          Text(parked ? "I'll ask my questions when it's back" : "This starts when it's back", style: .meta, color: .secondary)
        }.flexShrink(1)
      }
      .padding(14).background(.card).alignSelf(.stretch)
      if let problem = t.problem { Text(head(problem, 100), style: .meta, color: .secondary) }
      for c in note(s.hint ?? "Keep the Claude app open on your iPhone, or open it once your Mac is on.") { c }
      ButtonGroup(alignment: .start) {
        back("Home", .home, act).actionRole(.primary)
        if !parked, let cloud = p.spots.first(where: { $0.kind == .cloud }) { go(cloud, t, act, alone: false) }
        if !parked { change(t, act) }
        Button(label: "Remove", style: .outline) { Task { @MainActor in act.plan(t.id, .drop) } }
      }
    }
  }
}
