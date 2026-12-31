import ClaudeKit
import SwiftUI

// What the glasses show of a project, on the iPhone. The same pictures, and room for all of the words.
extension HudMirror {
  @ViewBuilder func projects(_ v: ProjectView) -> some View {
    let p = snap.projects ?? ProjectsPanel()
    if let spot = v.spot, let b = p.board(spot.project), let t = b.thread(spot.thread) {
      switch v {
      case .threads: rows(b.name, b.sorted.map { t in (Art.icon(ThreadLook(t)), t.title, t.status(), { @MainActor in act.project(.open(ProjectSpot(b.id, t.id))) }) })
      case .ideas: rows("\(b.name) suggests", b.ideas.map { i in (Art.icon(ThreadLook(topic: ThreadTopic.of(i.title), style: .working)), i.title, i.note, { @MainActor in act.project(.start(b.id, idea: i.title)) }) })
      case .moment: moment(b, t)
      case .merge: merge(b, t)
      case .told: told(p.told, b, t)
      case .ask where t.ask != nil, .thread where t.state == .needs && t.ask != nil: need(b, t)
      default: if spot.isLead { project(b) } else { thread(b, t) }
      }
    } else if v == .catchUp, !p.boards.catchUp.isEmpty {
      rows("Catching up", p.boards.catchUp.map { c in (Art.icon(ThreadLook(c.thread)), c.thread.id == ProjectBoard.lead ? c.board.name : c.thread.title, "\(c.board.name) · \(c.thread.why)", { @MainActor in act.project(.open(ProjectSpot(c.board.id, c.thread.id))) }) })
    } else if v == .which {
      rows("Which one?", p.choices.compactMap { s in
        guard let b = p.board(s.project), let t = b.thread(s.thread) else { return nil }
        return (s.isLead ? Art.tile(b) : Art.icon(ThreadLook(t)), s.isLead ? b.name : t.title, s.isLead ? b.status() : b.name, { act.project(.open(s)) })
      })
    } else {
      rows("Projects", p.boards.map { b in (Art.tile(b), b.name, b.status(), { @MainActor in act.show(.projects(.one(b.id))) }) })
    }
  }

  private typealias Row = (art: Art, title: String, sub: String, go: @MainActor () -> Void)

  private func rows(_ title: String, _ all: [Row]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      header(title, active: false)
      ScrollView(showsIndicators: false) {
        VStack(spacing: 8) {
          ForEach(Array(all.enumerated()), id: \.offset) { _, r in
            Button(action: r.go) {
              HStack(spacing: 12) {
                ArtView(art: r.art, width: 30)
                VStack(alignment: .leading, spacing: 1) {
                  SwiftUI.Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                  if !r.sub.isEmpty { SwiftUI.Text(r.sub).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
              }
              .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
          }
        }
      }
      hints
    }
  }

  @ViewBuilder private var hints: some View {
    if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
  }

  private func project(_ b: ProjectBoard) -> some View {
    // The same ones as on the glasses.
    let all = b.branches(), looks = all.map { switch $0 { case .thread(let t): ThreadLook(t); case .rest(let r): r.first.map { ThreadLook($0) } ?? ThreadLook(topic: nil, style: .idle) } }
    return VStack(alignment: .leading, spacing: 10) {
      header(b.name, active: false, trailing: b.tally)
      GeometryReader { g in
        VStack(spacing: 0) {
          ArtView(art: Art.wires(looks, height: 142), width: g.size.width)
          HStack(alignment: .top, spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.offset) { _, a in
              let w = 552 / Double(all.count), wide = g.size.width / Double(all.count)
              switch a {
              case .thread(let t):
                Button { act.project(.open(ProjectSpot(b.id, t.id))) } label: { ArtView(art: Art.column(ThreadLook(t), t.title, strong: t.state == .needs, width: w), width: wide) }
                  .buttonStyle(.plain).accessibilityLabel(t.title).accessibilityValue(t.status())
              case .rest(let r):
                Button { act.show(.projects(.threads(b.id))) } label: { ArtView(art: Art.more(r.map { ThreadLook($0) }, width: w), width: wide) }.buttonStyle(.plain).accessibilityLabel("\(r.count) more")
              }
            }
          }
        }
      }
      if let t = b.waiting.first { SwiftUI.Text(GlassesScreens.wants(t)).font(.footnote).lineLimit(2) }
      else if let says = GlassesScreens.said(b.lead) { SwiftUI.Text(says).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2) }
      hints
      HStack(spacing: 10) {
        if let t = b.waiting.first { hudButton(GlassesScreens.verb(t), "arrow.right", primary: true) { act.project(.open(ProjectSpot(b.id, t.id))) } }
        hudButton("Talk", "waveform", primary: b.waiting.isEmpty) { act.project(.say(ProjectSpot(b.id))) }
        if b.waiting.isEmpty { hudButton("Threads", "list.bullet") { act.show(.projects(.threads(b.id))) } }
      }
    }
  }

  private func who(_ b: ProjectBoard, _ t: ProjectThread, _ sub: String) -> some View {
    HStack(spacing: 14) {
      ThreadCircle(t, size: 52)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(t.id == ProjectBoard.lead ? b.name : t.title).font(Theme.title(20)).lineLimit(2)
        SwiftUI.Text(sub).font(.footnote).foregroundStyle(Theme.secondary)
      }
    }
  }

  private func thread(_ b: ProjectBoard, _ t: ProjectThread) -> some View {
    let spot = ProjectSpot(b.id, t.id)
    return VStack(alignment: .leading, spacing: 12) {
      header(b.name, active: t.state == .working)
      who(b, t, t.status())
      ScrollView(showsIndicators: false) {
        SwiftUI.Text(withoutLinks(t.stopped ?? t.last?.text ?? t.note, pulls: true)).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
      }
      hints
      HStack(spacing: 10) {
        if t.stopped != nil { hudButton("Try again", "arrow.clockwise", primary: true) { act.project(.retry(spot)) } }
        else if t.state == .working { hudButton("Need me?", "hand.raised", primary: true) { act.project(.needMe(spot)) } }
        hudButton("Talk", "waveform", primary: t.stopped == nil && t.state != .working) { act.project(.say(spot)) }
        if t.state == .working { hudButton("Stop", "stop.fill") { act.project(.stop(spot)) } }
        if snap.projects?.merging == true, t.pull?.canMerge == true, t.state == .review { hudButton("Merge", "arrow.triangle.merge") { act.show(.projects(.merge(spot))) } }
      }
    }
  }

  @ViewBuilder private func need(_ b: ProjectBoard, _ t: ProjectThread) -> some View {
    if let a = t.ask {
      let spot = ProjectSpot(b.id, t.id)
      VStack(alignment: .leading, spacing: 10) {
        who(b, t, t.id == ProjectBoard.lead ? t.why : "\(b.name) \(t.why)")
        ScrollView(showsIndicators: false) {
          VStack(alignment: .leading, spacing: 8) {
            SwiftUI.Text(t.asks ?? plainInline(a.text)).font(.headline)
            if a.tool != nil {
              CodeText(code: a.detail ?? "", lang: codeLang(tool: a.tool), size: 13)
              if let gap = missing(a.detail) { SwiftUI.Text(gap).font(.footnote).foregroundStyle(.orange) }
            }
            if a.late { SwiftUI.Text(a.unsaid ? "Open it there to see what it needs." : a.tool != nil ? "Answer this one in the Claude app on your phone." : "It takes the answer in the Claude app now.").font(.footnote).foregroundStyle(Theme.secondary) } else if a.tool == nil {
              ForEach(Array(a.options.enumerated()), id: \.offset) { i, o in
                Button { act.project(.answer(spot, ask: a.id, o)) } label: {
                  VStack(alignment: .leading, spacing: 1) {
                    SwiftUI.Text(o).font(.subheadline.weight(.semibold))
                    if a.notes.indices.contains(i), !a.notes[i].isEmpty { SwiftUI.Text(a.notes[i]).font(.caption).foregroundStyle(Theme.secondary) }
                  }
                  .multilineTextAlignment(.leading).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        hints
        HStack(spacing: 10) {
          if a.late { hudButton("OK", "checkmark", primary: true) { act.later() } }
          else if a.tool != nil {
            hudButton("Allow", "checkmark", primary: true) { act.project(.decide(spot, ask: a.id, allow: true)) }
            hudButton("Deny", "xmark") { act.project(.decide(spot, ask: a.id, allow: false)) }
          } else { hudButton("Say it", "waveform", primary: true) { act.project(.say(spot)) } }
          if !a.late { hudButton("Later", "clock") { act.later() } }
        }
      }
    }
  }

  private func merge(_ b: ProjectBoard, _ t: ProjectThread) -> some View {
    let spot = ProjectSpot(b.id, t.id)
    return VStack(alignment: .leading, spacing: 12) {
      header(b.name, active: false, trailing: t.pull.map { "#\($0.number)" })
      who(b, t, t.status())
      SwiftUI.Text(t.pull?.canMerge == true ? "Merge it?" : "Not yet").font(Theme.title(24))
      SwiftUI.Text(t.pull?.canMerge == true ? "The thread does the merging, and only when the checks pass." : t.pull?.checks == .failed ? "A check failed, so it can't go in yet." : "It can't go in anymore.").font(.footnote).foregroundStyle(Theme.secondary)
      Spacer(minLength: 0)
      hints
      HStack(spacing: 10) {
        hudButton(t.pull?.canMerge == true ? "Not yet" : "OK", "clock", primary: true) { act.show(.projects(.thread(spot))) }
        if t.pull?.canMerge == true { hudButton("Yes, merge", "checkmark") { act.project(.merge(spot)) } }
      }
    }
  }

  private func moment(_ b: ProjectBoard, _ t: ProjectThread) -> some View {
    GeometryReader { g in
      VStack(spacing: 8) {
        ArtView(art: Art.moment(ThreadLook(t), others: b.sorted.filter { $0.id != t.id && $0.state != .done }.map { ThreadLook($0) }), width: g.size.width)
        SwiftUI.Text(t.id == ProjectBoard.lead ? b.name : t.title).font(Theme.title(22)).lineLimit(2)
        SwiftUI.Text(t.id == ProjectBoard.lead ? t.why : "\(b.name) · \(t.why)").font(.footnote).foregroundStyle(Theme.secondary)
      }
      .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }
  }

  private func told(_ told: ToldPanel?, _ b: ProjectBoard, _ t: ProjectThread) -> some View {
    let spot = ProjectSpot(b.id, t.id), mine = told.flatMap { $0.spot == spot ? $0 : nil }, moved = mine?.answer.map { $0.new + $0.told } ?? []
    return VStack(alignment: .leading, spacing: 12) {
      header(b.name, active: mine?.sending == true)
      if let mine { SwiftUI.Text("“\(mine.text)”").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(3) }
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 10) {
          if let h = mine?.answer?.headline { SwiftUI.Text(h).font(Theme.title(22)) }
          ForEach(moved) { m in HStack(spacing: 10) { ThreadCircle(m, size: 30); SwiftUI.Text(m.title).font(.subheadline.weight(.medium)) } }
          if let says = mine?.answer?.says { MarkdownText(text: says, size: 15) }
          else if moved.isEmpty { SwiftUI.Text(mine?.sending == true ? "On its way…" : mine?.later == true ? "It's in the middle of something, and gets this as soon as it stops for a moment." : mine?.answers == true ? "It has your answer." : spot.isLead ? "It's working out who does this." : "It has your message.").font(.subheadline) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      hints
      HStack(spacing: 10) {
        hudButton("OK", "checkmark", primary: true) { act.show(.projects(spot.isLead ? .one(b.id) : .thread(spot))) }
        hudButton("Talk", "waveform") { act.project(.say(spot)) }
      }
    }
  }
}
