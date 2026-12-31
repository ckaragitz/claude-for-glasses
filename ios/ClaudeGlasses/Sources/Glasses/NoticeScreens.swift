import ClaudeKit
import MWDATDisplay
import UIKit

// The bell on the glasses: the number on Home and beside an answer, its list, and a job that didn't finish.
// Everything else on the list opens the card or the screen it already has.
extension GlassesScreens {
  /// What a screen shows of the bell. Nothing is drawn again while this stays the same: every new picture moves the focus.
  static func visible(_ screen: GlassesScreen, _ b: NoticeBook, page: Int = 0) -> [String] {
    let bell = ["\(b.count)", "\(b.dot)"]
    switch screen {
    case .home: return bell + ["\(b.isEmpty)", b.headline ?? ""]
    case .notices:
      let all = b.pages, on = min(page, max(all.count - 1, 0))
      return ["\(b.count)", "\(all.count)"] + (all.indices.contains(on) ? (all[on].needs + all[on].news).flatMap { [$0.id, $0.title, $0.says, "\($0.at)", "\($0.fresh)"] } : [])
    case .chat, .full, .run: return bell
    default: return []
    }
  }

  /// In color with a number while something needs them, and with a green dot for other news.
  @MainActor
  static func bell(_ b: NoticeBook) -> [any ViewComponent] {
    let picture = small(Art.bell(b.count > 0 ? .needs : b.dot ? .news : .quiet))
    return b.count > 0 ? [picture, Text("\(b.count)", style: .body)] : [picture]
  }

  /// On Home it's always in the same place, once there has been anything on it. `tight` is for when there's hardly room.
  @MainActor
  static func bellButton(_ b: NoticeBook, tight: Bool = false, _ act: GlassesActions) -> FlexBox {
    let button = FlexBox(direction: .row, spacing: 8, crossAlignment: .center, padding: tight ? EdgeInsets(top: 2, bottom: 2, leading: 10, trailing: 10) : EdgeInsets(top: 10, bottom: 10, leading: 14, trailing: 14)) { for c in bell(b) { c } }
    return button.background(.card).flexShrink(0).onTap { Task { @MainActor in act.show(.notices) } }
  }

  /// Beside an answer, where it only shows when there's something. They're in the middle of reading, so nothing else changes.
  @MainActor
  static func bellBeside(_ s: GlassesSnapshot, _ act: GlassesActions) -> [any ViewComponent] {
    s.fromBell || s.bell.count == 0 && !s.bell.dot ? [] : [bellButton(s.bell, tight: true, act)]
  }

  @MainActor
  static func notices(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let b = s.bell, pages = b.pages, at = min(s.page, max(pages.count - 1, 0)), none = b.count == 0
    let trailing = [b.tally, pages.count > 1 ? "\(at + 1)/\(pages.count)" : nil].compactMap { $0 }.joined(separator: " · ")
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      // There's no room for one more line, so what just happened takes the place of the name.
      header(s.hint.map { head($0, 44) } ?? "Notifications", trailing: trailing.isEmpty || s.hint != nil ? nil : trailing, image: ArtPicture.image(Art.bell(.quiet)))
      if none, at == 0 { Text("Nothing needs you", style: .heading) }
      if pages.isEmpty { Text("What needs you shows up here, and so does what's new.", style: .body, color: .secondary) }
      if pages.indices.contains(at) {
        for n in pages[at].needs { noticeRow(n, s, act) }
        if pages[at].titled { Text("News", style: .meta, color: .secondary) }
        for n in pages[at].news { noticeRow(n, s, act) }
      }
      ButtonGroup(alignment: .start) {
        if none { Button(label: "Talk", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary) }
        else { Button(label: "Catch up", iconName: .checkmark) { Task { @MainActor in act.notice(.catchUp) } }.actionRole(.primary) }
        back(s.assistant == nil ? "Home" : "Back", s.assistant == nil ? .home : .assistant, act)
        if at < pages.count - 1 { Button(label: "More", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.page(1) } } }
        else if at > 0 { Button(label: "First page", style: .secondary) { Task { @MainActor in act.page(-at) } } }
      }
    }
  }

  @MainActor
  static func noticeRow(_ n: Notice, _ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center, padding: EdgeInsets(top: 8, bottom: 8, leading: 8, trailing: 16)) {
      small(Art.icon(n.look))
      FlexBox(direction: .column, spacing: 0) {
        // On one line each, or the page gets too high and loses its top.
        Text(head(n.title, n.fresh ? 27 : 32), style: .body)
        // What it's about says more than when that was.
        Text(n.says.count > 24 && n.needsYou ? head(n.says, n.fresh ? 36 : 42) : "\(head(n.says, 24)) · \(at(n.at, s))", style: .meta, color: .secondary)
      }.flexGrow(1).flexShrink(1)
      if n.fresh { Text("New", style: .meta) }
    }
    .background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in act.notice(.open(n.id)) } }
  }

  /// A job that didn't get to its end, and what they can do about it.
  @MainActor
  static func failed(_ s: GlassesSnapshot, _ f: FailedJob, _ act: GlassesActions) -> FlexBox {
    let again = Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.notice(.retry(f.id)) } }
    let later = Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(f.from, trailing: s.nth ?? at(f.at, s), image: mark(for: f.mode))
      // All it did say is a press away.
      let title = FlexBox(direction: .column) { for a in art(Art.title(ThreadLook(topic: ThreadTopic.of(f.title), style: .stopped, mark: .stopped), "It didn't finish", f.title)) { a } }.alignSelf(.stretch)
      if f.hasJob { title.onTap { Task { @MainActor in act.notice(.job(f.id)) } } } else { title }
      Text(head(f.why, s.largeText ? 110 : 190), style: s.largeText ? .heading : .body)
      for c in note(s.hint ?? (s.fromBell ? nil : "Later keeps it in your notifications.")) { c }
      ButtonGroup(alignment: .start) {
        if f.canRetry { again.actionRole(.primary) }
        if s.fromBell {
          // Here they came to deal with it, so there's a way to be done with it.
          let done = Button(label: "Dismiss", style: f.canRetry ? .outline : .primary, iconName: f.canRetry ? .x : .checkmark) { Task { @MainActor in act.notice(.dismiss(f.id)) } }
          if f.canRetry { done } else { done.actionRole(.primary) }
        } else if f.hasJob, f.hears {
          let say = Button(label: "Say it", style: f.canRetry ? .secondary : .primary, iconName: .speechBubble) { Task { @MainActor in act.notice(.say(f.id)) } }
          if f.canRetry { say } else { say.actionRole(.primary) }
        }
        if !f.canRetry, !(f.hasJob && f.hears), !s.fromBell { later.actionRole(.primary) } else { later }
      }
    }
  }
}
