import ClaudeKit
import MWDATDisplay
import UIKit

// "Claude, I found a bug": what's wrong, exactly what goes on GitHub, and back to what they were doing.
// Keep this file free of `import SwiftUI`, like GlassesScreens.swift.

/// Everything about one report.
struct FeedbackPanel: Equatable, Sendable {
  var report: FeedbackReport
  /// What they were doing, to go on with. Nil when they were home, or it isn't there any more.
  var back: String? = nil
  /// The computer that logs it for them, by name. Nil when there's none.
  var computer: String? = nil
  /// None of their computers is answering.
  var away = false
}

/// What they can press on it. A yes carries the text it was drawn with, so it can't count for a newer one.
enum FeedbackPress: Equatable, Sendable {
  /// About this app, or about their own work.
  case about(app: Bool)
  case answer(String, to: String)
  case skip, say
  case log(turn: Int)
  case later, drop, goOn, leave
}

extension FeedbackReport {
  /// "A bug" or "An idea", for a header.
  var name: String { kind == .bug ? "A bug" : "An idea" }
  /// What Claude asks first.
  var opening: String { kind == .bug ? "What went wrong?" : "What's your idea?" }
}

extension FeedbackPanel {
  /// What became of it, in a line and one that explains it.
  var outcome: (String, String) {
    let r = report
    switch r.stage {
    case .posted: return (r.number.map { "Logged as #\($0)" } ?? "Logged", "Thank you. It's on GitHub.")
    case .held: return ("Kept on your iPhone", "This may be about security, so it doesn't go on a public page before it's fixed.")
    case .writing: return ("Saved on your iPhone", "I can't write it up right now. I'll ask you before anything goes out.")
    case _ where r.byHand: return ("Saved on your iPhone", r.opened ? "You were logging it yourself." : "Log it yourself in the app, under Settings, Feedback.")
    case _ where away: return ("Saved", "It goes on GitHub when \(computer ?? "your computer") is back.")
    default: return r.problem == nil ? ("Logging it", "\(computer ?? "Your computer") puts it on GitHub.") : ("Saved", "GitHub didn't answer. I'll try again.")
    }
  }

  /// There's nothing for them to do but go on.
  var isSettled: Bool { report.isSettled || report.isParked }
}

extension GlassesScreens {
  @MainActor
  static func feedback(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    if p.isSettled { return goOn(s, p, act) }
    switch p.report.stage {
    case .sorting: return sorting(s, p, act)
    case .telling: return telling(s, p, act)
    case .asking: return follow(s, p, act)
    case .ready: return reportCard(s, p, act)
    default: return writingUp(s, p, act)
    }
  }

  /// It could be about the work that's going on.
  @MainActor
  private static func sorting(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    let r = p.report
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(r.name, image: starburst)
      Text("Is this about the glasses app?", style: .heading)
      Text("“\(head(r.said.first ?? "", 90))”", style: .body, color: .secondary)
      for c in note(s.hint ?? "If it's about your own work, it goes there.") { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Yes", iconName: .checkmark) { Task { @MainActor in act.feedback(r.id, .about(app: true)) } }.actionRole(.primary)
        Button(label: "No, my work", style: .secondary) { Task { @MainActor in act.feedback(r.id, .about(app: false)) } }
        Button(label: "Cancel", style: .outline) { Task { @MainActor in act.feedback(r.id, .drop) } }
      }
    }
  }

  @MainActor
  private static func telling(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    let r = p.report
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header(r.name, image: starburst)
      Text(r.opening, style: .heading)
      for c in note(s.hint ?? "Tell me in your own words. Where you were waits for you.") { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.feedback(r.id, .say) } }.actionRole(.primary)
        Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.feedback(r.id, .drop) } }
      }
    }
  }

  @MainActor
  private static func writingUp(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    let r = p.report
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header(r.changes.isEmpty ? "Writing it up" : "Changing it", image: starburst)
      Text("“\(tail(r.changes.last ?? r.said.last ?? "", 90))”", style: .heading)
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(bursts[s.tick % bursts.count])
        FlexBox(direction: .column, spacing: 2) {
          Text("Leaving out what's private", style: .body)
          Text("You read it before anything goes out", style: .meta, color: .secondary)
        }.flexShrink(1)
      }
      .padding(14).background(.card).alignSelf(.stretch)
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Go on meanwhile", style: .secondary) { Task { @MainActor in act.feedback(r.id, .later) } }.actionRole(.primary)
        Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.feedback(r.id, .drop) } }
      }
    }
  }

  /// The one thing Claude still has to know.
  @MainActor
  private static func follow(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    let r = p.report, q = r.question ?? Asked("")
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      header("One question", trailing: r.name, image: starburst)
      Text(head(q.text, 120), style: q.text.count <= 80 ? .heading : .body)
      for o in q.options.prefix(3) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: .arrowRight, style: .outline)
          Text(head(o, 34), style: .body).flexShrink(1)
        }
        .padding(12).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.feedback(r.id, .answer(o, to: q.text)) } }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.feedback(r.id, .say) } }.actionRole(.primary)
        Button(label: "Skip", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.feedback(r.id, .skip) } }
        Button(label: "Later", style: .outline) { Task { @MainActor in act.feedback(r.id, .later) } }
      }
    }
  }

  /// Exactly what goes out, all of it. This is the only place a report is sent from.
  @MainActor
  private static func reportCard(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    let r = p.report, pages = feedbackPages(r.text, large: s.largeText), at = min(s.page, pages.count - 1), last = at == pages.count - 1
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header(pages.count > 1 ? "Goes on GitHub · \(at + 1)/\(pages.count)" : "Goes on GitHub", trailing: r.name, image: starburst)
      for piece in pages[at] {
        switch piece.kind {
        case .title: Text(piece.text, style: .heading)
        case .head: Text(piece.text, style: .meta, color: .secondary)
        case .body: Text(piece.text, style: s.largeText ? .heading : .body)
        }
      }
      for c in note(s.hint ?? (last ? "Anyone can read it there. Nothing else goes out." : nil)) { c }
      ButtonGroup(alignment: .start) {
        if last { Button(label: "Log it", iconName: .checkmark) { Task { @MainActor in act.feedback(r.id, .log(turn: r.turn)) } }.actionRole(.primary) }
        else { Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary) }
        Button(label: "Change", style: .secondary) { Task { @MainActor in act.feedback(r.id, .say) } }
        Button(label: "Later", style: .outline) { Task { @MainActor in act.feedback(r.id, .later) } }
      }
    }
  }

  /// What became of it, and back to where they were.
  @MainActor
  private static func goOn(_ s: GlassesSnapshot, _ p: FeedbackPanel, _ act: GlassesActions) -> FlexBox {
    let r = p.report, (what, more) = p.outcome
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(r.name, image: starburst)
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        Icon(name: r.stage == .posted ? .checkmarkCircle : r.stage == .held ? .exclamationTriangle : .arrowRight, style: r.stage == .approved ? .outline : .filled)
        FlexBox(direction: .column, spacing: 2) {
          Text(what, style: .body)
          Text(more, style: .meta, color: .secondary)
        }.flexShrink(1)
      }
      .padding(14).background(.card).alignSelf(.stretch)
      if let back = p.back {
        Text("Continue?", style: .heading)
        Text("Back to \(back)", style: .body, color: .secondary)
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if p.back != nil { Button(label: "Continue", iconName: .arrowRight) { Task { @MainActor in act.feedback(r.id, .goOn) } }.actionRole(.primary) }
        let home = Button(label: "Home", style: p.back == nil ? .primary : .outline) { Task { @MainActor in act.feedback(r.id, .leave) } }
        if p.back == nil { home.actionRole(.primary) } else { home }
      }
    }
  }

  // MARK: Pages

  struct FeedbackPiece: Equatable {
    enum Kind { case title, head, body }
    var kind: Kind
    var text: String
  }

  /// The whole report, as much on each page as fits. The display is 600 high and grows upwards, so what doesn't fit would be cut off at the
  /// top. This counts what's drawn: 48 for a line of a heading, 36 for one of the text, 28 for one of small print, 8 between things,
  /// and 192 for the header, the buttons and the margins. Two lines of small print always have room under it.
  static func feedbackPages(_ t: FeedbackText?, large: Bool) -> [[FeedbackPiece]] {
    guard let t else { return [[]] }
    func lines(_ s: String, _ wide: Int) -> [String] {
      s.split(separator: " ").reduce(into: [String]()) { out, w in
        if let last = out.last, last.count + 1 + w.count <= wide { out[out.count - 1] = "\(last) \(w)" } else { out.append(String(w)) }
      }
    }
    let room = 600 - 192 - 64, high = large ? 48 : 36, wide = large ? 24 : 37
    let title = lines(t.title, 25)
    var pages = [[FeedbackPiece(kind: .title, text: t.title)]], left = room - 48 * title.count
    for part in t.parts {
      var rest = lines(part.text, wide)[...]
      var headed = false
      while !rest.isEmpty {
        let over = 8 + (headed ? 0 : 28 + 8)
        // Its heading and at least two lines, or all there is.
        if left < over + high * min(2, rest.count) { pages.append([]); left = room + 8 }
        let fits = max(1, min(rest.count, (left - over) / high))
        if !headed { pages[pages.count - 1].append(FeedbackPiece(kind: .head, text: part.head)); headed = true }
        pages[pages.count - 1].append(FeedbackPiece(kind: .body, text: rest.prefix(fits).joined(separator: " ")))
        rest = rest.dropFirst(fits)
        left -= over + high * fits
      }
    }
    return pages
  }
}
