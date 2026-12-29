import ClaudeKit
import SwiftUI

// A task that isn't running yet, on the iPhone: the same questions, plan and places as on the glasses.

/// What there is to read, and the answers to pick from.
struct PlanBody: View {
  var panel: PlanPanel
  var press: (PlanPress) -> Void

  static func label(_ s: Spot) -> String {
    switch s.kind {
    case .computer: "Run on \(s.name)"
    case .cloud: "Run in the cloud"
    case .queue: "Queue for \(s.name)"
    }
  }

  static func symbol(_ s: Spot) -> String {
    switch s.kind {
    case .computer: "laptopcomputer"
    case .cloud: "cloud"
    case .queue: "clock"
    }
  }

  var body: some View {
    let t = panel.task, place = GlassesScreens.whereItRuns(panel)
    if let q = t.question {
      if t.asked.count > 1 { SwiftUI.Text("Question \(q.number) of \(t.asked.count)").font(.caption).foregroundStyle(Theme.secondary) }
      SwiftUI.Text(q.asked.text).font(.headline)
      ForEach(q.asked.options, id: \.self) { o in
        Button { press(.answer(o, to: q.asked.text)) } label: {
          SwiftUI.Text(o).font(.subheadline.weight(.semibold)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
      }
    } else if panel.waits {
      SwiftUI.Text(t.isParked ? "It's offline, so I'll ask my questions when it's back." : "This starts when it's back.").font(.subheadline)
      SwiftUI.Text("Keep Claude open on your iPhone, or open it once your Mac is on.").font(.footnote).foregroundStyle(Theme.secondary)
      if let problem = t.problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      // What they said yes to.
      steps(t)
    } else if t.isThinking {
      SwiftUI.Text(t.stage == .thinking ? "A question or two first, then a plan." : panel.doing ?? "Nothing starts until you say so.").font(.footnote).foregroundStyle(Theme.secondary)
    } else {
      if t.plan == nil { SwiftUI.Text("“\(t.words)”").font(.subheadline).foregroundStyle(Theme.secondary) }
      steps(t)
      if let result = t.plan?.result { SwiftUI.Text("You get: \(result)").font(.footnote).foregroundStyle(Theme.secondary) }
      if let note = t.plan?.worthKnowing { SwiftUI.Text(note).font(.footnote).foregroundStyle(Theme.secondary) }
      if let problem = t.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(place.0).font(.subheadline.weight(.semibold))
        SwiftUI.Text(place.1).font(.caption).foregroundStyle(Theme.secondary)
      }
    }
  }

  private func steps(_ t: PlannedTask) -> some View {
    ForEach(Array((t.plan?.steps ?? []).enumerated()), id: \.offset) { n, step in
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        SwiftUI.Text("\(n + 1).").foregroundStyle(Theme.secondary)
        SwiftUI.Text(step)
      }
      .font(.subheadline)
    }
  }
}

/// Its card on the Agents and Code tabs.
struct PlanCard: View {
  @Environment(AppModel.self) private var model
  var task: PlannedTask
  /// Kept in the model, so it survives a change of tab.
  @FocusState private var typing: Bool
  private var reply: Binding<String> { Binding(get: { model.drafts[task.id] ?? "" }, set: { model.drafts[task.id] = $0 }) }

  var body: some View {
    let p = model.panel(for: task)
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ModeMark(mode: RunSummary.planned(p).mode, active: task.isThinking, size: 30, mood: task.needsYou ? .asking : nil)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(task.title).font(.headline)
          SwiftUI.Text([task.project, p.label].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.accent)
        }
        Spacer()
        Menu {
          Button("Show on glasses") { model.show(.plan(task.id)) }
          if task.stage == .thinking || task.question != nil { Button("Skip the questions") { model.press(task.id, .skip) } }
          Button("Remove", role: .destructive) { model.press(task.id, .drop) }
        } label: {
          SwiftUI.Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Theme.secondary).hitTarget()
        }
        .accessibilityLabel("Options for \(task.title)")
      }
      PlanBody(panel: p) { model.press(task.id, $0) }
      if task.stage == .ready {
        if task.plan == nil { Button("Try again") { model.press(task.id, .retry) }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black) }
        ForEach(p.spots) { s in
          Button { model.press(task.id, .go(s, turn: task.turn)) } label: { Label(PlanBody.label(s), systemImage: PlanBody.symbol(s)).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered).tint(s == p.spots.first ? Theme.accent : nil)
        }
      } else if task.stage == .queued, let cloud = p.spots.first(where: { $0.kind == .cloud }) {
        Button { model.press(task.id, .go(cloud, turn: task.turn)) } label: { Label(PlanBody.label(cloud), systemImage: PlanBody.symbol(cloud)) }.buttonStyle(.bordered).tint(Theme.accent)
      }
      if task.question != nil || task.stage == .ready || task.stage == .queued {
        HStack {
          TextField(task.question != nil ? "Or type an answer…" : "What should be different?", text: reply).focused($typing).submitLabel(.send).onSubmit(send)
          Button(action: send) { SwiftUI.Image(systemName: "arrow.up.circle.fill").font(.title2).hitTarget() }
            .accessibilityLabel("Send").tint(Theme.accent).disabled(reply.wrappedValue.isEmpty)
        }
      }
    }
    .padding(14)
    .card()
    .attentionPulse(task.needsYou, cornerRadius: 22)
    .animation(.spring(duration: 0.4), value: task.turn)
  }

  private func send() {
    let text = reply.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    reply.wrappedValue = ""
    // The keyboard would cover the new plan.
    typing = false
    guard !text.isEmpty else { return }
    model.typed(text, about: task)
  }
}
