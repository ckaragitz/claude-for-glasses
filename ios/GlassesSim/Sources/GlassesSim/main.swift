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
          page: Int = 0, runs: [RunSummary] = [], photo: UIImage? = nil, tick: Int = 2, code: CodePanel? = nil,
          assistant: AssistantPanel? = nil, alert: Attention? = nil) -> GlassesSnapshot {
  GlassesSnapshot(screen: screen, listenIntent: intent, partialTranscript: partial, prompt: prompt, photo: photo, chat: chat,
                  page: page, runs: runs, visionEnabled: true, demo: false, tick: tick, code: code,
                  assistant: assistant, alert: alert, agentNames: ["Research", "Bookkeeper"], handsFree: true)
}
var scenes: [(String, String)] = []
@MainActor func write(_ name: String, _ caption: String, _ s: GlassesSnapshot) {
  let html = GlassesScreens.view(s, noop).html
  try! html.write(toFile: "\(out)/\(name).frag.html", atomically: true, encoding: .utf8)
  scenes.append((name, caption))
  shots[name] = s
}

// The README's animations: what the glasses are sent, twelve times a second.
var shots: [String: GlassesSnapshot] = [:]
var frames: [String: String] = [:]
@MainActor func movie(_ name: String, _ cuts: [(GlassesSnapshot, Double)]) {
  var list = "", tick = 0
  for (shot, seconds) in cuts {
    for _ in 0..<max(1, Int((seconds * 12.5).rounded())) {
      var s = shot
      if !moves(s) { tick = 0 }
      s.tick = tick
      tick += 1
      let html = GlassesScreens.view(s, noop).html
      let id = frames[html] ?? "f\(frames.count)"
      if frames[html] == nil { frames[html] = id; try! html.write(toFile: "\(out)/frames/\(id).frag.html", atomically: true, encoding: .utf8) }
      list += "file '\(id).png'\nduration 0.08\n"
    }
  }
  try! list.write(toFile: "\(out)/frames/\(name).txt", atomically: true, encoding: .utf8)
}
@MainActor func show(_ names: String..., for seconds: Double = 2.2) -> [(GlassesSnapshot, Double)] { names.map { (shots[$0]!, seconds) } }
/// The screens the app itself keeps moving. On any other, the marks stand still.
func moves(_ s: GlassesSnapshot) -> Bool {
  switch s.screen {
  case .listening: true
  case .chat: s.chat.isBusy
  case .assistant: s.assistant?.thinking ?? false
  case .wrapUp: s.assistant?.writing ?? false
  case .run(let id): s.run(id)?.feed.isBusy ?? false
  default: false
  }
}
/// Someone talking: the words arrive one at a time.
@MainActor func saying(_ words: String, _ s: GlassesSnapshot) -> [(GlassesSnapshot, Double)] {
  var quiet = s; quiet.partialTranscript = ""
  let w = words.split(separator: " ")
  return [(quiet, 1)] + w.indices.map { n in var t = s; t.partialTranscript = w[...n].joined(separator: " "); return (t, n == w.count - 1 ? 0.75 : 0.25) }
}
/// An answer arriving, from the first word to the last.
@MainActor func arriving(_ evs: [HudEvent], _ s: GlassesSnapshot) -> [(GlassesSnapshot, Double)] {
  var f = Feed(), cuts: [(GlassesSnapshot, Double)] = [], last = 0
  for e in evs {
    f.apply(e)
    var t = s; t.chat = f
    switch e {
    case .thinking: cuts.append((t, 1))
    case .step(_, .start, _, _, _): cuts.append((t, 2))
    case .text where f.text.count - last > 5: last = f.text.count; cuts.append((t, 0.08))
    case .done: cuts.append((t, 3))
    default: break
    }
  }
  return cuts
}

let chat = DemoChat(speed: 200)
let weather = await events(chat.ask("what's the weather this afternoon"))
let code = await events(chat.ask("a shell command to find big files"))
let look = await events(chat.ask("what grass is this", photo: Data([1])))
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
write("09-look-listen", "Look: photo, then ask", snap(.listening, intent: .look, partial: "what grass is this", photo: lookPhoto))
write("10-look-answer", "Look: answer", snap(.chat, prompt: "What grass is this?", chat: feed(look)))
write("11-agents-empty", "Agents", snap(.agents))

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

// Code mode (optional): several places to run, one active.
let demoSessions = try! await DemoCode(backend: .server).sessions()
let panel = CodePanel(label: "My Mac", sessions: demoSessions.map {
  CodeRow(id: $0.id, title: $0.title, detail: "\($0.project) · \($0.note ?? ($0.state == .earlier ? "20h ago" : "Working"))", state: $0.state, answerThere: $0.id == "demo-1")
}, targets: [
  TargetRow(id: "t1", name: "My Mac", detail: "Claude Code in your terminal", active: true),
  TargetRow(id: "t2", name: "Coding agent", detail: "family-photos, claude-for-glasses", active: false, kind: .agent),
  TargetRow(id: "t3", name: "Cloud box", detail: "Claude Code, always on", active: false, kind: .cloud),
])
var asleep = panel
asleep.offline = true
asleep.sessions = []
write("17-home-code", "Home with Code mode on", snap(.home, code: panel))
write("18-code-board", "Every session at once, what needs you first", snap(.code, code: panel))
write("18a-code-board-2", "The rest, a swipe away", snap(.code, page: 1, code: panel))
var which = snap(.code, code: panel)
which.hint = "A few match “shop api”. Say which, or tap it."
which.code?.only = ["demo-1", "demo-2", "demo-6", "demo-10"]
write("18a-code-which", "Two sound alike? It asks", which)
var waitingThere = Feed()
for e: HudEvent in [.text("**Has a question.** Answer it at your computer.\n\nShould Apple Pay go above the card form, or in the list with the others?"), .phase(.done, "Has a question"), .done(stopReason: "end_turn", elapsedMs: 0)] { waitingThere.apply(e) }
write("18a-code-open", "Open one, then on to the next", snap(.run("demo-1"), runs: [RunSummary(id: "demo-1", title: "shop-api: Checkout redesign", feed: waitingThere, mode: .code)], code: panel))
write("18b-code-switch", "Code: send it somewhere else", snap(.destinations, code: panel))
write("18c-code-offline", "Laptop closed? Switch", snap(.code, code: asleep))
write("19-code-listen", "Say it, and it lands in your terminal", snap(.listening, intent: .codePickup(sessionId: "demo-3"), partial: "can you look into this middleware for auth", tick: 1, code: panel))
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
write("20-code-working", "Claude Code working", snap(.run("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: codeWorking, mode: .code)], code: panel))
write("21-code-approval", "Claude Code asks first", snap(.approval("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: codeAsking, mode: .code)], code: panel))
write("22-code-done", "PR opened", snap(.run("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: codeDone, mode: .code)], code: panel))
func told(_ q: String, _ a: String) -> GlassesSnapshot { var f = Feed(); f.apply(.phase(.done, "Done")); f.apply(.text(a)); f.done = true; return snap(.chat, prompt: q, chat: f) }
let edit = Approval(id: "e", tool: "Edit", summary: "Edit intro.swift", action: "Edit intro.swift",
  code: exactTarget("edit", ["file_path": "Sources/Clips/intro.swift", "old_string": "let frames = 30\nplay(every: 0.45)", "new_string": "let frames = 60\nplay(every: 0.25, looping: true)"]))
var editing = codeWorking; editing.apply(.approval(edit))
write("21b-code-edit", "Edits read as a diff", snap(.approval("c1"), runs: [RunSummary(id: "c1", title: codeTitle, feed: editing, mode: .code)], code: panel))
write("06b-code-swift", "Code in color", told("How do I debounce in Swift?", "**Cancel the last task, then wait.**\n\n```swift\nfunc search(_ text: String) {\n  task?.cancel()\n  task = Task {\n    try await Task.sleep(for: .seconds(0.3))\n    await run(text) // only the last\n  }\n}\n```"))
// Away from the desk: the terminal wants you.
write("23-alert", "You walked away. It needs an OK", snap(.alert, code: panel, alert: Attention(
  id: "a", kind: .approval, sessionId: "demo-3", title: "Look into the auth middleware", project: "shop-api", text: "npm test -- auth", requestId: "r")))
let exact = "git fetch origin && git rebase origin/main && npm ci && npm test -- auth --coverage && docker build -t shop-api:release . && docker push registry.example.com/shop-api:release && kubectl rollout restart deployment/shop-api -n production"
let longAsk = Attention(id: "a2", kind: .approval, sessionId: "demo-3", title: "Ship the auth fix", project: "shop-api", text: exact, requestId: "r2")
write("23b-alert-long", "A long command shows in full first", snap(.alert, code: panel, alert: longAsk))
write("23c-alert-end", "Allow comes after the last page", snap(.alert, page: 1, code: panel, alert: longAsk))
var paused = feed(agentEvents) { if case .step(_, .start, _, "Editing a file", _) = $0 { return true }; return false }
paused.apply(.question(Question(id: "budget:500", text: "This has used its $5 limit. Spend up to $5 more?", options: ["Add $5", "Stop here"])))
write("30-budget", "It stops at your limit", snap(.question("r1"), runs: [RunSummary(id: "r1", title: "Compare e-bikes under $2,000", feed: paused)]))
write("31-help", "“Claude, what can I say?”", snap(.help, code: panel))
var ring = snap(.reminder); ring.ringing = Reminder(text: "Call Sam about the security review", at: Date())
write("32-reminder", "A reminder", ring)
write("33-remind-set", "Set by voice", told("Remind me at five to call Sam about the security review", "I'll remind you at 5:00 PM: call Sam about the security review"))
write("34-brief", "“Claude, brief me”", told("Brief me on my day", "**Acme renewal at 2:00 with Priya.**\n\n- You owe her the pricing sheet\n- She wants to sign by October 14\n- Dentist at 4:30, so leave by 4:10"))
write("35-promises", "It keeps track of what you said you'd do", told("What did I promise Priya?", "**The pricing sheet, by Friday.** You also said you'd bring Sam's security answers."))
var still = AssistantPanel(); still.checkingIn = true; still.minutes = 61
write("36-still-going", "Assistant never runs on unnoticed", snap(.assistant, assistant: still))
var bigger = told("What's the weather this afternoon?", "**71° and clear until 7.** No coat needed. It gets windy after dark.")
bigger.largeText = true
// The app's own logic, on a made-up day.
func at(_ h: Int, _ m: Int = 0) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())! }
let review = CalendarItem(title: "Acme renewal", start: at(14), end: at(15), people: ["Priya Shah"])
let day = [review, CalendarItem(title: "Dentist", start: at(16, 30), end: at(17))]
var graph = MemoryGraph()
graph.merge(MemoryDelta(entries: [.init(kind: .person, name: "Priya Shah", note: "Runs operations at Acme"),
                                  .init(kind: .todo, name: "Send the pricing sheet", note: "Promised on Monday", owner: "me", due: "today"),
                                  .init(kind: .todo, name: "Set up a call with finance", note: "Before October 14", owner: "Priya Shah")],
                        ties: [.init(from: "Send the pricing sheet", to: "Priya Shah", label: "for"), .init(from: "Set up a call with finance", to: "Priya Shah", label: "owns")]))
var morning = snap(.home); morning.greeting = "Good morning, Alex"
morning.greetingLine = DayPlan.morning(day, todos: graph.nodes.filter { $0.kind == .todo }, reminders: [], at: at(8))
write("40-morning", "The first time you put them on", morning)
var before = snap(.headsUp); before.headsUp = DayPlan.headsUp([CalendarItem(title: review.title, start: Date().addingTimeInterval(8 * 60 + 5), end: Date().addingTimeInterval(4000), people: review.people)], memory: graph)
write("41-heads-up", "Ten minutes before you meet", before)
var promised = live; promised.board = DemoAssistant.boards[1]; promised.board.title = "Acme renewal"; promised.minutes = 24
promised.result = "**Acme signs by October 14.** Sam gets a security review first.\n\n- **You:** send Priya the pricing sheet by Friday"
promised.handoffs = [.slides, .document]
var offered = snap(.wrapUp, assistant: promised); offered.offer = Offer(text: "Remind you Friday at 9 to send Priya the pricing sheet?", yes: "Remind me")
write("42-offer", "You promised something. It noticed", offered)
var onCall = AssistantPanel(); onCall.checkingIn = true; onCall.pause = .call; onCall.minutes = 18
write("43-on-a-call", "Your phone rings, it stops listening", snap(.assistant, assistant: onCall))
var sure = AssistantPanel(board: DemoAssistant.boards[1]); sure.confirmingWrap = true; sure.minutes = 24
write("44-wrap-sure", "One tap is never the end of a meeting", snap(.assistant, assistant: sure))
write("45-quiet", "“Claude, go quiet”", snap(.quiet))
var failed = AssistantPanel(board: DemoAssistant.boards[1]); failed.problem = "Claude is busy right now."
write("46-wrap-failed", "Nothing said is lost", snap(.wrapUp, assistant: failed))
write("37-large", "Bigger text", bigger)
var down = Feed(); down.apply(.error("Claude is busy right now. Try again in a moment.", retryable: true))
var retry = snap(.chat, prompt: "What's the weather?", chat: down); retry.canRetry = true
write("38-retry", "One tap to try again", retry)
var asked = codeWorking
asked.apply(.question(Question(id: "q", text: "Expired tokens: refresh them, or sign the user out?", options: ["Refresh them", "Sign out"])))
write("24-question", "Claude asks, you pick", snap(.question("c1"), runs: [RunSummary(id: "c1", title: "Look into the auth middleware", feed: asked, mode: .code)], code: panel))

// Assistant
var live = AssistantPanel(board: DemoAssistant.boards[0], hearing: "Sam says security has to sign off", minutes: 4)
write("25-assistant", "Assistant: a live board", snap(.assistant, tick: 0, code: panel, assistant: live))
live.board = DemoAssistant.boards[1]
live.hearing = "okay let's go with October fourteenth"
live.minutes = 12
write("26-assistant-nudge", "Assistant: something worth saying", snap(.assistant, tick: 1, code: panel, assistant: live))
let wrapped = await DemoAssistant(about: nil).finish()
live.result = "**Acme signs by October 14.** Sam gets a security review first.\n\n- **Priya:** set up a call with finance\n- Open: who signs off on the budget"
live.board.title = wrapped.title
live.handoffs = [.slides, .document]
write("27-assistant-wrap", "Assistant: wrap up, then hand it off", snap(.wrapUp, tick: 2, code: panel, assistant: live))
let deck = try! await DemoCode(speed: 200).start("Make the Acme renewal deck", at: .cowork)
var deckEvents: [HudEvent] = []
for await e in deck.events { deckEvents.append(e); if case .done = e { break } }
var workOrPersonal = Feed()
workOrPersonal.apply(.question(Question(id: "first", text: "Is this for work or personal?", options: ["Work", "Personal"])))
write("27b-work-or-personal", "Work or personal?", snap(.question("d"), runs: [RunSummary(id: "d", title: "Acme renewal deck", feed: workOrPersonal, mode: .assistant)]))
write("28-deck-working", "“Let's make a presentation”", snap(.run("d"), runs: [RunSummary(id: "d", title: "Acme renewal deck", feed: feed(deckEvents) { if case .step(_, .start, _, "Designing the slides", _) = $0 { return true }; return false }, mode: .assistant)]))
write("29-deck-done", "The deck, made in Cowork on your Mac", snap(.run("d"), runs: [RunSummary(id: "d", title: "Acme renewal deck", feed: feed(deckEvents), mode: .assistant)]))
let away = try! await DemoAgents(speed: 200).start(makePrompt(.slides, request: "Make the Acme renewal deck", notes: nil, inCowork: false))
var awayEvents: [HudEvent] = []
for await e in away.events { awayEvents.append(e); if case .done = e { break } }
awayEvents.append(.note("In your Google Drive: Acme renewal.pptx"))
write("33-deck-by-agent", "Mac asleep: an agent makes it", snap(.run("d"), runs: [RunSummary(id: "d", title: "Acme renewal deck", feed: feed(awayEvents), mode: .assistant)]))
movie("ask", show("01-home", for: 1.25) + saying("what's the weather this afternoon", snap(.listening)) + arriving(weather, snap(.chat, prompt: "What's the weather this afternoon?"))
  + saying("a shell command to find big files", snap(.listening)) + arriving(code, snap(.chat, prompt: "A shell command to find big files")))
movie("look", saying("what grass is this", snap(.listening, intent: .look, photo: lookPhoto)) + show("10-look-answer", for: 3))
movie("agents", show("11-agents-empty", "12-agent-working", "13-approval", "14-agent-done", "16-home-agents"))
movie("code", show("17-home-code", "18-code-board") + saying("can you look into this middleware for auth", snap(.listening, intent: .codePickup(sessionId: "demo-3"), code: panel))
  + show("20-code-working", "21b-code-edit", "24-question", "22-code-done"))
movie("board", show("18-code-board", "18a-code-board-2", for: 2.5) + saying("what needs me?", snap(.listening, code: panel)) + show("18a-code-open", for: 3)
  + saying("tell the glasses app one to fix the intro stutter", snap(.listening, code: panel)) + show("20-code-working", "18-code-board", for: 2.5))
movie("assistant", show("25-assistant", "26-assistant-nudge", "27-assistant-wrap", "27b-work-or-personal", "28-deck-working", "29-deck-done", for: 2.5))
movie("everyday", saying("brief me", snap(.listening)) + show("34-brief", "35-promises", "33-remind-set", "32-reminder", for: 2.5))
movie("ahead", show("40-morning", "41-heads-up", "42-offer", "43-on-a-call", "45-quiet", for: 2.8))
movie("away", show("23-alert", "23b-alert-long", "23c-alert-end", "18c-code-offline", "18b-code-switch", for: 2.5))
try! scenes.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n").write(toFile: "\(out)/scenes.tsv", atomically: true, encoding: .utf8)
print("wrote \(scenes.count) scenes")
