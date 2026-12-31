import ClaudeKit
import SwiftUI

// The bell on the iPhone: the same list as on the glasses, with room to answer right on it.

/// Left of the gear on every tab, with how many things need them.
struct BellButton: View {
  @Environment(AppModel.self) private var model
  @Binding var open: Bool

  var body: some View {
    let count = model.notices.count, dot = model.notices.dot
    // From iOS 26 on, a toolbar has a badge of its own, and cuts off anything that sticks out of a button.
    if #available(iOS 26, *) {
      button(count, dot).badge(count)
    } else {
      button(count, dot).overlay(alignment: .topTrailing) {
        if count > 0 {
          SwiftUI.Text("\(count)").font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
            .background(.red, in: Capsule()).offset(x: 6, y: -5).allowsHitTesting(false).accessibilityHidden(true)
        }
      }
    }
  }

  private func button(_ count: Int, _ dot: Bool) -> some View {
    Button { open = true } label: {
      if count == 0, dot {
        SwiftUI.Image(systemName: "bell.badge").symbolRenderingMode(.palette).foregroundStyle(Theme.green, Theme.accent)
      } else {
        SwiftUI.Image(systemName: count > 0 ? "bell.fill" : "bell")
      }
    }
    .accessibilityLabel("Notifications").accessibilityValue(model.notices.headline ?? "Nothing new")
  }
}

struct NotificationsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  /// Leads to where it's from.
  var go: (String) -> Void

  var body: some View {
    let needs = model.notices.needs, news = model.notices.news
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if needs.isEmpty {
            nothing(news.isEmpty)
          } else {
            label("NEEDS YOU · \(needs.count)")
            ForEach(needs) { NoticeCard(notice: $0, go: go) }
          }
          if !news.isEmpty {
            label("NEWS").padding(.top, 8)
            VStack(spacing: 0) { ForEach(news) { NewsRow(notice: $0, go: go) } }.padding(.vertical, 4).card(22)
          }
        }
        .padding(.horizontal, 16).padding(.bottom, 24)
        .animation(.snappy, value: needs.map(\.id))
        .animation(.snappy, value: news.map(\.id))
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Theme.background)
      .navigationTitle("Notifications")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
    }
    .tint(Theme.accent)
    // They've seen what's on it, so none of it still has to come up on the glasses by itself.
    .onChange(of: phase == .active ? model.notices.all.map(\.id) : [], initial: true) { _, ids in model.onBell { $0.list(ids) } }
  }

  private func label(_ s: String) -> some View {
    SwiftUI.Text(s).font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
  }

  private func nothing(_ empty: Bool) -> some View {
    VStack(spacing: 4) {
      SwiftUI.Text("Nothing needs you").font(.title3.weight(.bold))
      if empty { SwiftUI.Text("What needs you shows up here, and so does what's new.").font(.subheadline).foregroundStyle(Theme.secondary) }
    }
    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 28).card(22)
  }
}

/// Something that needs them, with everything it takes to answer. Its name leads to where it's from.
private struct NoticeCard: View {
  @Environment(AppModel.self) private var model
  var notice: Notice
  var go: (String) -> Void
  /// Why it can't be tried again.
  @State private var problem: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.canOpen(notice) { Button { go(notice.id) } label: { head(true) }.buttonStyle(.plain).accessibilityHint("Opens it") } else { head(false) }
      content
      // It comes back with the reason when what they did about it didn't get through.
      if let problem = problem ?? model.stuck[notice.id] { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
    }
    .padding(14).frame(maxWidth: .infinity, alignment: .leading).card(22)
    .transition(.opacity)
  }

  private func head(_ opens: Bool) -> some View {
    HStack(spacing: 12) {
      ThreadCircle(look: notice.look, size: 44)
      VStack(alignment: .leading, spacing: 1) {
        SwiftUI.Text(notice.title).font(.body.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
        HStack(spacing: 4) {
          let whose = model.whose(notice)
          if !whose.isEmpty { SwiftUI.Text("\(whose) ·").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1) }
          Ago(date: notice.at)
        }
      }
      Spacer(minLength: 0)
      if notice.fresh { Pill(text: "New", color: Theme.accent) }
      if opens { SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary) }
    }
    .contentShape(Rectangle())
  }

  @ViewBuilder private var content: some View {
    if notice.kind == .failed { broke } else {
      switch notice.source {
      case .run(let id): if let r = model.runs.first(where: { $0.id == id }) { job(r) }
      case .alert(let id, _, _): if let a = model.alerts.first(where: { $0.id == id }) { session(a) }
      case .thread(let spot): if let t = model.thread(spot), let a = t.ask { thread(spot, t, a) }
      case .plan(let id): if let t = model.task(id) { plan(t) }
      case .report(let id): if let r = model.report(id) { report(r) }
      case .reminder, .unstarted: EmptyView()
      }
    }
  }

  // MARK: A yes or no, or an answer

  @ViewBuilder private func job(_ r: RunModel) -> some View {
    if let a = r.feed.approval {
      wants(a.action, a.tool)
      ExactApproval(text: a.code ?? "", tool: a.tool) { model.decide(runId: r.id, approvalId: a.id, allow: $0, quietly: true) }.id(a.id)
    } else if let q = r.feed.question {
      asked(q.text)
      ForEach(q.options, id: \.self) { o in Choice(text: o) { model.answer(runId: r.id, questionId: q.id, with: o, quietly: true) } }
      AnswerField(key: r.id) { if !model.answer(runId: r.id, questionId: q.id, with: $0, quietly: true) { model.drafts[r.id] = $0 } }
    }
  }

  @ViewBuilder private func session(_ item: AlertItem) -> some View {
    let a = item.attention
    if a.kind == .approval {
      wants(approvalAction((a.tool ?? "bash").lowercased()), a.tool)
      ExactApproval(text: a.text, tool: a.tool) { model.settle(item, allow: $0, quietly: true) }.id(item.id)
    } else {
      if !a.text.isEmpty { asked(a.text) }
      buttons {
        main("Open") { go(notice.id) }
        other("Dismiss") { model.dismiss(alert: item) }
      }
    }
  }

  @ViewBuilder private func thread(_ spot: ProjectSpot, _ t: ProjectThread, _ a: ProjectThread.Ask) -> some View {
    asked(t.asks ?? a.text)
    if a.tool != nil {
      if a.late { ExactApproval(text: a.detail ?? "", tool: a.tool).id(a.id) }
      else { ExactApproval(text: a.detail ?? "", tool: a.tool, waits: model.deciding.contains(a.id)) { model.decideThread(spot, ask: a.id, allow: $0, quietly: true) }.id(a.id) }
    } else if !a.late {
      ForEach(Array(a.options.enumerated()), id: \.offset) { i, o in
        // The answer goes to the question it was drawn with, and never to a newer one.
        Choice(text: o, note: a.notes.indices.contains(i) ? a.notes[i] : "", best: a.best == i) { model.answerThread(spot, ask: a.id, with: o, quietly: true) }
      }
      AnswerField(key: "project/\(spot.project)/\(spot.thread)") { model.answerThread(spot, ask: a.id, with: $0, quietly: true) }
    }
    if a.late {
      if !a.unsaid { SwiftUI.Text(a.tool != nil ? "Only the Claude app can take your answer to this one." : "It takes the answer in the Claude app now.").font(.footnote).foregroundStyle(Theme.secondary) }
      OpenInClaude(url: t.url ?? model.board(spot.project)?.url, label: "Open in Claude").buttonStyle(.bordered)
    }
  }

  @ViewBuilder private func plan(_ t: PlannedTask) -> some View {
    if let q = t.question {
      asked(q.asked.text)
      ForEach(q.asked.options, id: \.self) { o in Choice(text: o) { model.typed(o, about: t, to: q.asked.text) } }
      AnswerField(key: t.id) { if !model.typed($0, about: t, to: q.asked.text) { model.drafts[t.id] = $0 } }
    } else {
      asked(t.problem ?? t.plan?.result.map { "You get: \($0)" } ?? "Nothing starts until you say so.")
      // They read all of it before they say yes.
      buttons { main("Read the plan") { go(notice.id) } }
    }
  }

  @ViewBuilder private func report(_ r: FeedbackReport) -> some View {
    asked(r.stage == .asking ? r.question?.text ?? "Claude has a question about it." : r.stage == .ready ? "Read it before anything goes out." : "It waits for your words.")
    buttons { main(r.stage == .ready ? "Read it" : "Answer") { go(notice.id) } }
  }

  // MARK: It didn't finish

  @ViewBuilder private var broke: some View {
    let job = model.failedJob(notice.id), stopped = stoppedThread
    asked(job?.why ?? stopped?.stopped.map(plainInline) ?? "It ended before it was done.")
    let again = job?.canRetry ?? stopped?.hears ?? false
    buttons {
      if again { main("Try again") { problem = model.retry(notice: notice.id, quietly: true) } }
      if model.canOpen(notice) { if again { other("Open") { go(notice.id) } } else { main("Open") { go(notice.id) } } }
      other("Dismiss") { model.dismiss(notice: notice.id) }
    }
  }

  private var stoppedThread: ProjectThread? {
    guard case .thread(let spot) = notice.source else { return nil }
    return model.thread(spot)
  }

  // MARK: Pieces

  private func wants(_ action: String, _ tool: String?) -> some View {
    SwiftUI.Text("Wants to: \(fullAction(action, tool: tool))").font(.subheadline)
  }

  @ViewBuilder private func asked(_ s: String) -> some View {
    // A whole message can be the question, and an address in it can be opened.
    if s.count > 160 || s.contains("://") { MarkdownText(text: s, size: 15) } else { SwiftUI.Text(plainInline(s)).font(.subheadline) }
  }

  private func buttons(@ViewBuilder _ all: () -> some View) -> some View { HStack(spacing: 8) { all() } }

  private func main(_ title: String, _ press: @escaping () -> Void) -> some View {
    Button(action: press) { wide(title) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Theme.accent).foregroundStyle(.black)
  }

  private func other(_ title: String, _ press: @escaping () -> Void) -> some View {
    Button(action: press) { wide(title) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
  }

  private func wide(_ s: String) -> some View { SwiftUI.Text(s).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity).padding(.vertical, 5) }
}

/// In their own words. What they've typed stays, also when they go and look at it first.
private struct AnswerField: View {
  @Environment(AppModel.self) private var model
  var key: String
  var send: (String) -> Void

  var body: some View {
    let text = Binding(get: { model.drafts[key] ?? "" }, set: { model.drafts[key] = $0 }), empty = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    HStack(spacing: 4) {
      TextField("Or type an answer…", text: text, axis: .vertical).font(.subheadline).lineLimit(1...4).submitLabel(.send).onSubmit(go).sends(text, go)
      Button(action: go) { SwiftUI.Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(empty ? Theme.secondary : Theme.accent).hitTarget() }
        .buttonStyle(.plain).disabled(empty).accessibilityLabel("Send")
    }
    .padding(.leading, 16).background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private func go() {
    let said = (model.drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !said.isEmpty else { return }
    model.drafts[key] = ""
    send(said)
  }
}

/// Something new, or what they did about something. It leads to where it's from.
private struct NewsRow: View {
  @Environment(AppModel.self) private var model
  var notice: Notice
  var go: (String) -> Void

  var body: some View {
    let opens = model.canOpen(notice)
    Button { go(notice.id) } label: {
      HStack(spacing: 12) {
        ThreadCircle(look: notice.look, size: 40)
        VStack(alignment: .leading, spacing: 1) {
          SwiftUI.Text(notice.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          HStack(spacing: 4) {
            SwiftUI.Text("\(notice.says) ·").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
            Ago(date: notice.at)
          }
        }
        Spacer(minLength: 0)
        if notice.fresh { Pill(text: "New", color: Theme.accent) }
        if opens { SwiftUI.Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary) }
      }
      .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
    }
    .buttonStyle(.plain).disabled(!opens)
  }
}

// MARK: What the glasses show of it

extension HudMirror {
  /// There's room to scroll here, so nothing is on another page.
  var noticeList: some View {
    let b = snap.bell
    return VStack(alignment: .leading, spacing: 10) {
      header("Notifications", active: false, trailing: b.tally)
      if b.count == 0 { SwiftUI.Text("Nothing needs you").font(Theme.title(22)) }
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(b.needs) { noticeRow($0) }
          if !b.news.isEmpty { SwiftUI.Text("News").font(.caption).foregroundStyle(Theme.secondary) }
          ForEach(b.news) { noticeRow($0) }
        }
      }
      if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
      HStack(spacing: 10) {
        if b.count > 0 { hudButton("Catch up", "checkmark", primary: true) { act.notice(.catchUp) } } else { hudButton("Talk", "waveform", primary: true) { act.listen(.command) } }
        hudButton("Home", "house") { act.show(.home) }
      }
    }
  }

  private func noticeRow(_ n: Notice) -> some View {
    Button { act.notice(.open(n.id)) } label: {
      HStack(spacing: 12) {
        ArtView(art: Art.icon(n.look), width: 30)
        VStack(alignment: .leading, spacing: 1) {
          SwiftUI.Text(n.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          SwiftUI.Text("\(n.says) · \(GlassesScreens.at(n.at, snap))").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        Spacer(minLength: 0)
        if n.fresh { SwiftUI.Text("New").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
      }
      .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
  }

  func didntFinish(_ f: FailedJob) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      header(f.from, active: false, trailing: snap.nth)
      HStack(spacing: 14) {
        ThreadCircle(look: ThreadLook(topic: ThreadTopic.of(f.title), style: .stopped, mark: .stopped), size: 52)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text("It didn't finish").font(Theme.title(20))
          SwiftUI.Text(f.title).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
        }
      }
      ScrollView(showsIndicators: false) { SwiftUI.Text(f.why).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading) }
      if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
      HStack(spacing: 10) {
        if f.canRetry { hudButton("Try again", "arrow.clockwise", primary: true) { act.notice(.retry(f.id)) } }
        if f.hasJob { hudButton("Open", "arrow.right", primary: !f.canRetry) { act.notice(.job(f.id)) } }
        // The same as on the glasses: from the list, they came to deal with it.
        if snap.fromBell { hudButton("Dismiss", "xmark") { act.notice(.dismiss(f.id)) } } else { hudButton("Later", "clock") { act.later() } }
      }
    }
  }
}
