import ClaudeKit
import MWDATDisplay
import UIKit

// Renders the iPhone app's real glasses screens (GlassesScreens.swift) for scripted demo moments.
let out = CommandLine.arguments[1]
let noop = GlassesActions(listen: { _ in }, look: {}, show: { _ in }, decide: { _, _, _ in }, stopRun: { _ in }, page: { _ in })

func events(_ s: AsyncStream<HudEvent>) async -> [HudEvent] { var a: [HudEvent] = []; for await e in s { a.append(e) }; return a }
func feed(_ evs: [HudEvent], until stop: (HudEvent) -> Bool = { _ in false }) -> Feed {
  var f = Feed(); for e in evs { f.apply(e); if stop(e) { break } }; return f
}
func snap(_ screen: GlassesScreen, intent: ListenIntent = .ask, partial: String = "", prompt: String? = nil, chat: Feed = Feed(),
          page: Int = 0, runs: [RunSummary] = [], photo: UIImage? = nil, tick: Int = 2, code: CodePanel? = nil) -> GlassesSnapshot {
  GlassesSnapshot(screen: screen, listenIntent: intent, partialTranscript: partial, prompt: prompt, photo: photo, chat: chat,
                  page: page, runs: runs, visionEnabled: true, demo: false, tick: tick, code: code)
}
var scenes: [(String, String)] = []
@MainActor func write(_ name: String, _ caption: String, _ s: GlassesSnapshot) {
  let html = GlassesScreens.view(s, noop).html
  try! html.write(toFile: "\(out)/\(name).frag.html", atomically: true, encoding: .utf8)
  scenes.append((name, caption))
}

let chat = DemoChat(speed: 200)
let weather = await events(chat.ask("what's the weather this afternoon"))
let code = await events(chat.ask("a shell command to find big files"))
let look = await events(chat.ask("what plant is this", photo: Data([1])))
var story = await events(DemoChat(speed: 200).ask("explain how a heat pump works"))
story = story.map { if case .text(let t) = $0 { return .text(t) }; return $0 }
let longText = "**A heat pump moves heat instead of making it.** It works like a fridge running in reverse.\n\nA refrigerant absorbs heat from the outside air, even when it's cold out. A compressor squeezes that refrigerant, which raises its temperature a lot.\n\nThe hot refrigerant then releases its heat indoors through a coil. In summer, a valve flips the flow so the same system cools your home.\n\nBecause it moves heat rather than burning fuel, it can deliver three to four units of heat for every unit of electricity."

write("01-home", "Home", snap(.home))
write("02-listening", "Listening", snap(.listening, partial: "what's the weather this afternoon"))
write("03-thinking", "Thinking, live summary", snap(.chat, prompt: "What's the weather this afternoon?", chat: feed(weather) { if case .thinking(let t) = $0 { return t.contains("key numbers") }; return false }))
write("04-searching", "Searching the web", snap(.chat, prompt: "What's the weather this afternoon?", chat: feed(weather) { if case .step(_, .start, _, _, _) = $0 { return true }; return false }))
write("04b-writing", "Streaming, with cursor", snap(.chat, prompt: "What's the weather this afternoon?", chat: feed(weather) { if case .text(let t) = $0 { return t.hasPrefix("71") }; return false }))
write("05-answer", "Answer with key fact", snap(.chat, prompt: "What's the weather this afternoon?", chat: feed(weather)))
write("06-code", "Code answer", snap(.chat, prompt: "A shell command to find big files", chat: feed(code)))
var long = Feed(); long.apply(.phase(.done, "Done")); long.apply(.text(longText)); long.apply(.done(stopReason: "end_turn", elapsedMs: 4200))
write("07-long-p1", "Long answer, page 1", snap(.chat, prompt: "Explain how a heat pump works", chat: long))
write("08-long-p2", "Long answer, page 2", snap(.chat, prompt: "Explain how a heat pump works", chat: long, page: 1))
let lookPhoto = UIImage(path: ProcessInfo.processInfo.environment["PHOTO"] ?? "")
write("09-look-listen", "Look: photo, then ask", snap(.listening, intent: .look, partial: "what plant is this", photo: lookPhoto))
write("10-look-answer", "Look: answer", snap(.chat, prompt: "What plant is this?", chat: feed(look)))
write("11-agents-empty", "Agents (none yet)", snap(.agents))

// An agent run, captured at a few moments.
let run = try! await DemoAgents(speed: 200).start("fix the date bug in my app")
var agentEvents: [HudEvent] = []
for await e in run.events {
  agentEvents.append(e)
  if case .approval(let a) = e { await run.decide(a.id, allow: true) }
  if case .done = e { break }
}
let title = "Fix the date bug in my app"
let working = feed(agentEvents) { if case .step(_, .start, _, "Editing a file", _) = $0 { return true }; return false }
let asking = feed(agentEvents) { if case .approval = $0 { return true }; return false }
let finished = feed(agentEvents)
write("12-agent-working", "Agent working", snap(.run("r1"), runs: [RunSummary(id: "r1", title: title, feed: working)]))
write("13-approval", "Agent asks first", snap(.approval("r1"), runs: [RunSummary(id: "r1", title: title, feed: asking)]))
write("14-agent-done", "Agent reports back", snap(.run("r1"), runs: [RunSummary(id: "r1", title: title, feed: finished)]))
var research = Feed(phase: .searching, phaseLabel: "Reading a page")
write("16-home-agents", "Home with an agent running", snap(.home, runs: [RunSummary(id: "r2", title: "Research the best carry-on bag", feed: research)]))
write("15-agents-list", "Agents list", snap(.agents, runs: [
  RunSummary(id: "r2", title: "Research the best carry-on bag", feed: research),
  RunSummary(id: "r1", title: title, feed: finished),
]))
_ = research

// Code mode (optional): your own Claude Code, picked up from the glasses.
let panel = CodePanel(label: "Your Claude Code", pickUp: [
  CodeRow(id: "k1", title: "Add motion to the glasses app", detail: "claude-for-glasses · 6m ago"),
  CodeRow(id: "k2", title: "Speed up the photo upload", detail: "family-photos · 3h ago"),
])
write("17-home-code", "Home with Code mode on", snap(.home, code: panel))
write("18-code-pickup", "Code: pick up a desk session", snap(.code, code: panel))
write("19-code-listen", "Code: say what to look into", snap(.listening, intent: .codePickup(sessionId: "k1"), partial: "why does the intro clip stutter", code: panel))
let codeRun = try! await DemoCode(speed: 200).start("fix the intro clip stutter in claude-for-glasses", project: nil)
var codeEvents: [HudEvent] = []
for await e in codeRun.events {
  codeEvents.append(e)
  if case .approval(let a) = e { await codeRun.decide(a.id, allow: true) }
  if case .done = e { break }
}
let codeTitle = "claude-for-glasses: Fix the intro clip stutter"
let codeWorking = feed(codeEvents) { if case .step(_, .start, _, "Editing a file", _) = $0 { return true }; return false }
let codeAsking = feed(codeEvents) { if case .approval = $0 { return true }; return false }
let codeDone = feed(codeEvents)
write("20-code-working", "Claude Code working", snap(.run("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: codeWorking, isCode: true)], code: panel))
write("21-code-approval", "Claude Code asks first", snap(.approval("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: codeAsking, isCode: true)], code: panel))
write("22-code-done", "PR opened", snap(.run("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: codeDone, isCode: true)], code: panel))
try! scenes.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n").write(toFile: "\(out)/scenes.tsv", atomically: true, encoding: .utf8)
print("wrote \(scenes.count) scenes")
