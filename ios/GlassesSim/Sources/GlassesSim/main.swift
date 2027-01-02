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
write("07-long-p1", "Long answer, short version", snap(.chat, prompt: "Explain how a heat pump works", chat: long))
write("08-long-p2", "Long answer, page 2", snap(.full(nil), prompt: "Explain how a heat pump works", chat: long, page: 1))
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
var placed = snap(.home, code: panel)
placed.place = "Defaults"
write("17b-home-place", "With an API key and a Mac, there's a switch", placed)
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
var ring = snap(.reminder); ring.ringing = Reminder(text: "Call Sam about the security review", at: at(17))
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
var mic = snap(.micTest); mic.micTest = MicTest.Going(way: .call, round: .people)
write("45-mic-starting", "The microphone test, while it starts", mic)
mic.micTest?.stage = .say
write("45-mic-say", "And when it hears them", mic)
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
// A long job, from saying it to what to say next.
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
/// The events of a job, each so many seconds after it began.
func job(_ evs: [(Double, HudEvent)]) -> Feed {
  var f = Feed(phase: .thinking, phaseLabel: "Starting Claude Code")
  for (s, e) in evs { f.apply(.heard(t0.addingTimeInterval(s), thinking: false)); f.apply(e) }
  return f
}
func step(_ at: Double, _ took: Double?, _ icon: StepIcon, _ now: String, _ past: String, _ line: String, small: String? = nil, out: String? = nil) -> [(Double, HudEvent)] {
  var evs: [(Double, HudEvent)] = [(at, .step(id: line, status: .start, icon: icon, label: now, detail: nil)), (at, .words(id: line, StepWords(now: now, past: past, small: small, line: line)))]
  if let took { evs += [(at + took, .step(id: line, status: .end, icon: icon, label: "Done", detail: nil)), (at + took, .words(id: line, StepWords(out: out)))] }
  return evs
}
/// The screen some seconds in. The computer was heard from `silent` seconds before that.
@MainActor func during(_ screen: GlassesScreen, _ f: Feed, at s: Double, silent: Double = 3, asked: String? = "Fix the stutter in the intro, then run the tests", panel p: CodePanel? = nil, page: Int = 0) -> GlassesSnapshot {
  var f = f; f.contact = t0.addingTimeInterval(s - silent)
  var shot = snap(screen, page: page, runs: [RunSummary(id: "long", title: "Photo Book: Fix the stutter in the intro", feed: f, mode: .code, asked: asked)], code: p ?? calm)
  shot.now = t0.addingTimeInterval(s)
  return shot
}
var calm = panel; calm.sessions = panel.sessions.filter { $0.state != .needs }
var looked: [(Double, HudEvent)] = [(0, .began), (4, .phase(.thinking, "Thinking")), (6, .said("I'll look at how the display decides when to redraw."))]
looked += step(8, 2, .file, "Reading display.cpp", "Read display.cpp", "Read(display.cpp)")
looked += step(11, 1, .file, "Reading intro.cpp", "Read intro.cpp", "Read(intro.cpp)")
looked += step(13, 1, .file, "Reading frames.h", "Read frames.h", "Read(frames.h)")
looked.append((18, .said("The intro draws the whole screen again while the clip plays.")))
looked += step(20, 1, .pencil, "Editing display.cpp", "Edited display.cpp", "Update(display.cpp)", small: "6 added, 2 removed")
let testing = looked + step(35, nil, .terminal, "Running the tests", "Ran the tests", "Bash(npm test)", small: "npm test")
var spoken = snap(.listening, intent: .codeTask, partial: "and when that's done run the tests", code: calm)
spoken.draft = Draft(intent: .codeTask, words: "In the photo book, the intro stutters when the clip starts. Find out why, fix it without making the clip any shorter,")
write("50-say-more", "A longer job. Pausing doesn't send it", spoken)
var checking = snap(.check, code: calm)
checking.draft = Draft(intent: .codeTask, words: spoken.draft!.words, title: "Fix the stutter in the intro", steps: ["Find out why the intro stutters", "Fix it without shortening the clip", "Run the tests", "Tell you what changed"], project: "Photo Book")
write("51-check", "What it came down to, before it goes", checking)
var unread = checking; unread.draft?.title = nil; unread.draft?.reading = true; unread.draft?.project = nil
write("51b-check-words", "Your own words, until there's a list", unread)
var sent = snap(.starting, code: calm); sent.sending = Sending(title: "Fix the stutter in the intro, then run the tests", project: "Photo Book", since: t0); sent.now = t0.addingTimeInterval(1)
write("52-got-it", "It arrived", sent)
write("53-steps", "What it has done, and what it's doing", during(.run("long"), job(testing), at: 83))
let plan: [PlanItem] = [PlanItem("Find out why it stutters", .done), PlanItem("Fix the redraw", .done), PlanItem("Run the tests", now: "Running the tests", .doing), PlanItem("Say what changed")]
let planned = job(looked + [(22, .plan(plan))] + step(35, nil, .terminal, "Running the tests", "Ran the tests", "Bash(npm test)", small: "npm test"))
write("54-plan", "A bigger job shows its plan", during(.run("long"), planned, at: 83))
let between: [PlanItem] = [PlanItem("Find out why it stutters", .done), PlanItem("Fix the redraw", .done), PlanItem("Run the tests", .done), PlanItem("Say what changed", now: "Writing down what changed")]
write("54b-plan-between", "Between two parts of the plan", during(.run("long"), job(looked + step(35, 78, .terminal, "Running the tests", "Ran the tests", "Bash(npm test)", small: "npm test", out: "42 tests passed") + [(79, .plan(between))]), at: 83))
write("54c-plan-thinking", "The tests are done, and it's thinking", during(.run("long"), job(looked + [(22, .plan(plan))] + step(35, 60, .terminal, "Running the tests", "Ran the tests", "Bash(npm test)", small: "npm test", out: "1 of 42 tests failed")), at: 83))
write("55-desktop", "The same lines as on your Mac", during(.desktop("long"), job(testing), at: 83))
var working1 = during(.home, job(testing), at: 83)
working1.code?.sessions = []
write("56-home-working", "Home, while it works", working1)
write("57-thinking", "Still thinking", during(.run("long"), job(looked), at: 43))
write("58-nothing-new", "Nothing new for a minute", during(.run("long"), job(testing), at: 98))
write("59-lost", "Your Mac went to sleep", during(.run("long"), job(testing), at: 183, silent: 90))
let answer = "**The intro doesn't stutter anymore.** It redrew the whole screen while the clip played. Now it waits until the clip ends."
let ending: [(Double, HudEvent)] = [(240, .next(["Commit this and open a pull request", "Check the outro for the same problem", "Show me the timing before and after"])), (241, .phase(.done, "Done")), (241, .done(stopReason: "end_turn", elapsedMs: 241_000))]
let tested = looked + step(35, 190, .terminal, "Running the tests", "Ran the tests", "Bash(npm test)", small: "npm test", out: "42 passed")
write("60-result", "Done, and what you could say next", during(.run("long"), job(tested + [(230, .text(answer))] + ending), at: 260))
let report = answer + "\n\n## What I changed\n\n- `display.cpp` waits for the clip before it draws\n- `intro.cpp` tells it when the clip is over\n\nI ran the tests three times. All 42 pass, and the intro takes as long as before.\n\n## Worth knowing\n\nThe outro draws the same way, so it may stutter on older screens too. I left it alone, because you only asked about the intro.\n\n1. Try it on the real screen\n2. Tell me if the outro does it too"
let reported = job(tested + [(230, .text(report))] + ending)
write("61-result-long", "The short version of a long answer", during(.run("long"), reported, at: 260))
write("62-full", "All of it, a page at a time", during(.full("long"), reported, at: 260, page: 1))
write("62b-full-end", "The last page", during(.full("long"), reported, at: 260, page: 9))
write("63-ideas", "What next?", during(.ideas("long"), reported, at: 260))
let halted: [(Double, HudEvent)] = [(90, .phase(.done, "Stopped")), (90, .done(stopReason: "interrupted", elapsedMs: 90_000))]
write("64-stopped", "Stopped", during(.run("long"), job(testing + halted), at: 92))
var there = calm; there.sessions = [CodeRow(id: "long", title: "Fix the stutter in the intro", detail: "Photo Book", state: .working, watchOnly: true)]
var mixed = calm
mixed.sessions = [CodeRow(id: "a", title: "Fix the stutter in the intro", detail: "Photo Book · Stopped", state: .done, cut: true), CodeRow(id: "b", title: "Add gift cards", detail: "Shop API · All tests pass", state: .done)]
write("64b-board-stopped", "One that was stopped", snap(.code, code: mixed))
var dozing = mixed; dozing.offline = true
var unsent = snap(.code, code: dozing); unsent.hint = "“Fix the stutter in the intro” wasn't sent."
write("64c-not-sent", "Your Mac isn't answering", unsent)
// The same screens for a job that was given to an agent, which their Mac does.
@MainActor func handedOff(_ s: GlassesSnapshot) -> GlassesSnapshot {
  var s = s
  s.runs[0] = RunSummary(id: "long", title: "Compare three printers for the photo book", feed: s.runs[0].feed, mode: .agents, onComputer: true, asked: "Compare three printers for the photo book")
  return s
}
var passing = snap(.starting, code: calm); passing.sending = Sending(title: "Compare three printers for the photo book", since: t0, mode: .agents); passing.now = t0.addingTimeInterval(9)
write("70-agent-starting", "An agent's job, on its way", passing)
let research1 = [(0, .began), (4, .phase(.thinking, "Thinking"))] as [(Double, HudEvent)] + step(20, 6, .globe, "Reading printers.example", "Read printers.example", "Fetch(printers.example)") + step(30, nil, .globe, "Searching the web", "Searched the web", "Web Search(photo book printers)", small: "photo book printers")
write("71-agent-steps", "An agent's job on your Mac", handedOff(during(.run("long"), job(research1), at: 53)))
write("72-agent-quiet", "Nothing new for a while", handedOff(during(.run("long"), job(research1), at: 130)))
write("73-agent-lost", "Your Mac went to sleep", handedOff(during(.run("long"), job(research1), at: 130, silent: 90)))
write("74-agent-done", "An agent's job is done", handedOff(during(.run("long"), job(tested + [(230, .text(answer))] + ending), at: 260)))
write("75-agent-home", "Home, while an agent works", handedOff(during(.home, job(research1), at: 53)))
// Everything they handed over: what's running, what's new, and what came out.
let printers = during(.run("long"), job(tested + [(230, .text(answer))] + ending), at: 260).runs[0].feed
@MainActor func handedOver(_ screen: GlassesScreen, page: Int = 0, running: Bool = true) -> GlassesSnapshot {
  var s = handedOff(during(screen, job(research1), at: 53))
  s.page = page
  func over(_ id: String, _ title: String, _ hours: Double, _ files: [String] = [], fresh: Bool = false, stopped: Bool = false, code: Bool = false) -> RunSummary {
    var f = printers
    if stopped { f.stopReason = "interrupted"; f.phaseLabel = "Stopped" }
    f.contact = s.now
    return RunSummary(id: id, title: title, feed: f, mode: code ? .code : .agents, onComputer: true, asked: title, handed: code, fresh: fresh, ended: s.now.addingTimeInterval(-hours * 3600), files: files)
  }
  s.runs = (running ? s.runs : []) + [
    over("deck", "A deck about the photo book", 0.2, ["Photo book.pptx"], fresh: true),
    over("cover", "Photo Book: Fix the cover", 1.5, code: true),
    over("plan", "Plan the spring print run", 2, stopped: true),
    over("flyer", "A flyer for the book fair", 50, ["Flyer.pdf", "Flyer.png"]),
    over("paper", "Compare paper weights", 74),
  ]
  return s
}
write("76-jobs", "Everything you handed over", handedOver(.agents))
var justSent = handedOver(.agents); justSent.runs.insert(.starting(Sending(title: "Find a frame for the cover photo", since: justSent.now, mode: .agents)), at: 0)
write("76b-jobs-starting", "The moment it's sent", justSent)
var sentHome = justSent; sentHome.screen = .home
write("76c-home-starting", "Home, right after sending", sentHome)
write("77-jobs-more", "The rest of them", handedOver(.agents, page: 1))
write("78-job-file", "A finished job, and its file", handedOver(.run("deck")))
write("79-home-new", "Home, when something new came out", handedOver(.home, running: false))
write("79b-home-both", "Home, with one running and one new", handedOver(.home))
write("65-watching", "Watching a session on your Mac", during(.run("long"), job(testing), at: 83, asked: nil, panel: there))
there.sessions[0].state = .needs; there.sessions[0].watchOnly = false
let asks: [(Double, HudEvent)] = [(30, .text("Two ways to fix it: wait for the clip to end, or draw only what changed. Waiting is simpler. Which one do you want?")), (30, .next(["Wait for the clip to end", "Draw only what changed"])), (31, .phase(.done, "Done")), (31, .done(stopReason: "end_turn", elapsedMs: 31_000))]
write("66-waiting", "Your Mac is waiting for you", during(.run("long"), job(looked + asks), at: 271, asked: nil, panel: there))
write("67-chat-short", "A long answer in Chat", told("How does a heat pump work?", longText))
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
// A task before it runs: a couple of questions, then the plan, and where.
let onMac = Spot(.computer, target: "m", name: "My Mac", detail: "On your Claude plan"), inCloud = Spot(.cloud, target: "m", name: "Cloud", detail: "Keeps going when My Mac sleeps")
let whenBack = Spot(.queue, target: "m", name: "My Mac", detail: "Starts when My Mac is back"), byKey = Spot(.cloud, name: "Cloud", detail: "Now, with your API key")
let asked2 = [Asked("Which cover shows the wrong day?", options: ["The front cover", "Every cover", "Only old books"]), Asked("Should it show the time too?", options: ["Only the day", "Day and time"])]
let coverPlan = TaskPlan(title: "Fix the date on the cover", steps: ["Read the day in the wearer's own time zone, not in London's", "Use that on the front and back cover", "Add a test for a photo taken near midnight", "Run all the tests"],
                         result: "Covers show the day the photo was taken", note: "The calendar page uses the same code, so its days may change too.")
@MainActor func planning(_ screen: GlassesScreen = .plan("p"), kind: PlannedTask.Kind = .code, words: String = "the date on the cover is a day off, fix that", title: String = "Fix the date on the cover", project: String? = "Photo Book",
                         spots: [Spot] = [onMac, inCloud], doing: String? = nil, large: Bool = false, _ change: (inout PlannedTask) -> Void) -> GlassesSnapshot {
  var t = PlannedTask(words, kind: kind, title: title, project: project, id: "p")
  change(&t)
  var s = snap(screen, code: CodePanel(label: "My Mac", sessions: []))
  s.largeText = large
  let mac = Around(computers: [.init(id: "m", name: "My Mac", awake: spots.first?.kind != .queue)], key: spots.count > 1)
  s.runs = [.planned(PlanPanel(task: t, spots: spots, only: spots.count == 1 ? mac.onlyThere(t) : nil, doing: doing, since: s.now.addingTimeInterval(-7), waitsFor: t.waitsFor == nil ? nil : "My Mac"))]
  return s
}
/// Where it runs is on the last one.
func onLastPage(_ s: GlassesSnapshot) -> GlassesSnapshot { var s = s; s.page = 9; return s }
func answered(_ t: inout PlannedTask) { t.ask(asked2, for: t.turn); t.answer("The front cover", to: asked2[0].text); t.answer("Only the day", to: asked2[1].text) }
func planned(_ t: inout PlannedTask) { answered(&t); t.planned(coverPlan, for: t.turn) }
write("80-plan-thinking", "Claude thinks of what to ask", planning { _ in })
write("81-plan-question", "A question before it starts", planning { $0.ask(asked2, for: $0.turn) })
write("82-plan-reading", "It reads the project, and changes nothing", planning(doing: "Reading dates.ts") { answered(&$0) })
write("83-plan-ready", "The plan, and where it runs", planning { planned(&$0) })
var ear = planning(.listening) { planned(&$0) }
ear.listenIntent = .plan("p"); ear.partialTranscript = "leave the calendar page alone"
write("84-plan-change", "“Leave the calendar page alone”", ear)
write("85-plan-offline", "Your Mac is off: queue it, or use the cloud", onLastPage(planning(kind: .job(.agent), words: "find an e-bike under 2000", title: "Find an e-bike for the commute", project: nil, spots: [whenBack, byKey]) {
  $0.skip(); $0.planned(TaskPlan(title: "Find an e-bike for the commute", steps: ["Compare tests of e-bikes under 2,000 euros", "Keep the ones that go 60 kilometers on a charge", "Check prices at shops near Leiden", "Write a page with the best three"], note: "Prices are from today and may change."), for: $0.turn) }))
write("86-plan-only-mac", "Only your Mac has the project", onLastPage(planning(spots: [whenBack]) { planned(&$0) }))
write("87-plan-queued", "It starts when your Mac is back", planning { planned(&$0); _ = $0.approve(turn: $0.turn, whenBack) })
write("87b-plan-parked", "No key and no Mac, so it asks later", planning { $0.park(until: "m", for: $0.turn) })
write("88-plan-failed", "No plan this time", planning { answered(&$0); $0.couldntPlan("You've reached your Claude plan's limit for now.", for: $0.turn) })
write("88b-plan-didnt-start", "It didn't start, and nothing is lost", onLastPage(planning { planned(&$0); _ = $0.approve(turn: $0.turn, onMac); $0.couldntStart("There's no project called Photo Book on this machine.") }))
let longSteps = ["Read the day in the wearer's own time zone, wherever the photo was taken", "Show that day on the front and the back cover, in the language of the book", "Leave the calendar page and the index exactly as they are now", "Add tests for photos taken around midnight in three time zones", "Run all the tests and print one cover to check"]
write("89-plan-long", "A long plan has two pages", planning { answered(&$0); $0.planned(TaskPlan(title: "Fix the date on the front and back cover", steps: longSteps, note: coverPlan.note), for: $0.turn) })
var long2 = planning { answered(&$0); $0.planned(TaskPlan(title: "Fix the date on the front and back cover", steps: longSteps, note: coverPlan.note), for: $0.turn) }
long2.page = 1
write("89b-plan-long-end", "Where it runs is on the last one", long2)
write("89c-plan-large", "The plan in bigger text", planning(large: true) { planned(&$0) })
var guessed = coverPlan
guessed.unread = "I couldn't read Photo Book first, so this may need a change."
write("89d-plan-unread", "Written without a look at the project, and it says so", onLastPage(planning(spots: [whenBack]) { answered(&$0); $0.planned(guessed, for: $0.turn) }))
write("90-plan-home", "Home, with a plan that's ready", planning(.home) { planned(&$0) })
var both = planning(.home) { planned(&$0) }
both.alert = longAsk
write("90c-plan-home-alert", "Work that's stuck goes before a plan", both)
write("90b-plan-home-queued", "Home, with one in the queue", planning(.home) { planned(&$0); _ = $0.approve(turn: $0.turn, whenBack) })
var lists = handedOver(.agents)
lists.runs += [planning { planned(&$0) }.runs[0], planning(kind: .job(.slides), title: "Slides about bees", project: nil) { $0.skip() }.runs[0], planning(kind: .job(.agent), title: "Find an e-bike", project: nil) { $0.skip(); $0.planned(coverPlan, for: $0.turn); $0.title = "Find an e-bike"; _ = $0.approve(turn: $0.turn, whenBack) }.runs[0]]
lists.runs[lists.runs.count - 3].handed = true
write("91-plan-jobs", "Plans and queued tasks on the list", lists)
write("92-plan-board", "The same on the Code board", planning(.code) { planned(&$0); _ = $0.approve(turn: $0.turn, whenBack) })
// "Claude, I found a bug": what was up waits, and nothing goes out before they've read it.
let where_ = FeedbackScene(screen: "An answer in Chat", steps: ["set a timer", "asked Claude something"], setup: "App 1.0 (1), iOS 27.3.1, real glasses, Chat on Local")
let bugText = FeedbackText(title: "The timer doesn't ring while an answer is up", parts: [
  .init("What happened", "The wearer set a timer and then asked a question. The timer ran out while the answer was on the display, and nothing rang."),
  .init("What should have happened", "The timer should ring over an answer."),
  .init("Where", "Screen: An answer in Chat. Just before: set a timer, then asked Claude something. App 1.0 (1), iOS 27.3.1, real glasses, Chat on Local. A bug, logged from the app (0f3a9c21)."),
])
@MainActor func reporting(_ kind: FeedbackKind = .bug, said: String? = "my timer ran out and nothing rang", sure: Bool = true, screen: GlassesScreen = .feedback("0f3a9c21"), back: String? = "“The weather in Lisbon”", computer: String? = "My Mac",
                          away: Bool = false, large: Bool = false, page: Int = 0, _ change: (inout FeedbackReport) -> Void) -> GlassesSnapshot {
  var r = FeedbackReport(kind, said: said, sure: sure, scene: where_, id: "0f3a9c21")
  change(&r)
  var s = snap(screen)
  s.largeText = large
  s.page = page
  s.feedback = FeedbackPanel(report: r, back: back, computer: computer, away: away)
  return s
}
func wrote(_ r: inout FeedbackReport) { r.wrote(bugText, for: r.turn) }
func yes(_ r: inout FeedbackReport) { wrote(&r); _ = r.approve(turn: r.turn) }
let everyTime = Asked("Does it happen every time, or only now and then?", options: ["Every time", "Now and then", "Only this once"])
var telling = reporting(said: nil, screen: .listening) { _ in }
telling.listenIntent = .feedback("0f3a9c21", asks: "What went wrong?")
write("95-feedback-listening", "“Claude, I found a bug”", telling)
telling.partialTranscript = "my timer ran out while I was reading an answer and nothing rang"
write("95b-feedback-heard", "They say it in their own words", telling)
write("95c-feedback-telling", "Nothing was heard, so there's a button", reporting(said: nil) { _ in })
write("96-feedback-sorting", "It could be about their own work", reporting(said: "there's a bug, the save button does nothing", sure: false) { _ in })
write("97-feedback-writing", "Claude writes it up", reporting { _ in })
write("98-feedback-question", "One question at most", reporting { $0.ask(everyTime, for: $0.turn) })
var replying = reporting(screen: .listening) { $0.ask(everyTime, for: $0.turn) }
replying.listenIntent = .feedback("0f3a9c21", asks: everyTime.text)
write("98b-feedback-answer", "Its answers while it listens", replying)
write("99-feedback-ready", "Exactly what everyone can read", reporting { wrote(&$0) })
write("99b-feedback-ready-end", "The rest of it, and the yes", reporting(page: 9) { wrote(&$0) })
for n in 0..<4 { write("99c-feedback-large-\(n + 1)", "The same in bigger text", reporting(large: true, page: n) { wrote(&$0) }) }
write("100-feedback-logged", "It's on GitHub. Back to what they were doing", reporting { yes(&$0); $0.posted(41, "https://github.com") })
write("100b-feedback-logged-home", "They were on the home screen", reporting(back: nil) { yes(&$0); $0.posted(41, "https://github.com") })
write("100c-feedback-logging", "On its way", reporting { yes(&$0) })
write("100d-feedback-asleep", "Their Mac is off, so it waits", reporting(away: true) { yes(&$0) })
write("100e-feedback-by-hand", "No Mac to log it, so it's on the iPhone", reporting(computer: nil) { yes(&$0); $0.notPosted("No computer", byHand: true) })
write("100f-feedback-held", "A security hole stays off the public page", reporting { $0.hold(for: $0.turn) })
write("100g-feedback-parked", "Nobody could write it up", reporting(away: true) { $0.park("Not connected", for: $0.turn) })
// Claude Projects: made-up ones, so nothing private gets into a picture.
func thread(_ id: String, _ title: String, _ state: ProjectThread.State, _ change: (inout ProjectThread) -> Void = { _ in }) -> ProjectThread {
  var t = ProjectThread(id: id, title: title, state: state)
  t.at = Date() - 240
  change(&t)
  return t
}
let cover = thread("cover", "Cover shows the wrong day", .needs) {
  $0.ask = .init(id: "a1", text: "Which day should the cover show?", options: ["The day of the photos", "The day of the order"], best: 0, at: Date() - 240)
}
let upload = thread("upload", "Faster photo upload", .review) {
  $0.said = [.init(you: false, text: "Photos go up three at a time now. A book of 60 takes 20 seconds. It was a minute.")]
  $0.pull = .init(url: "https://github.com/example/photo-book/pull/48", number: 48, title: "Faster photo upload", checks: .passed, files: 4)
}
let preview = thread("preview", "Print preview", .working) {
  $0.session = "here"
  $0.steps = [PlanItem("Turn pages with a swipe", .done), PlanItem("Zoom with two fingers", .done), PlanItem("Run all the tests", now: "Running all the tests", .doing), PlanItem("Open a pull request")]
}
func photoBook(_ threads: [ProjectThread], says: String? = "One answer from you, then the cover is done. The rest is on track.", _ change: (inout ProjectBoard) -> Void = { _ in }) -> ProjectBoard {
  var b = ProjectBoard(id: "book", name: "Photo Book", threads: threads)
  if let says { b.lead.said = [.init(you: false, text: says)] }
  b.at = Date() - 30
  change(&b)
  return b
}
let stoppedOne = thread("share", "Share a book by link", .needs) { $0.stopped = "Claude has no access to the photo-share repository on GitHub." }
let doneOnes = (0..<5).map { thread("done\($0)", ["Fix the title font", "Photo captions", "Add dark mode", "Test on old phones", "Rename the album page"][$0], .done) }
let book = photoBook([cover, upload, preview] + doneOnes)
let shopKey = thread("keys", "Move sign-in to passkeys", .needs) {
  $0.ask = .init(id: "p1", text: "Add a column for passkeys, only on the test server", at: Date() - 240, tool: "Bash", detail: "npm run db:migrate -- --env test")
}
var shop = ProjectBoard(id: "shop", name: "Shop Checkout", threads: [shopKey, thread("cards", "Save cards for later", .working)])
shop.at = Date() - 240
var trail = ProjectBoard(id: "trail", name: "Trail Map", threads: [thread("a", "Offline maps", .working), thread("b", "Search for trails", .working)])
trail.at = Date() - 3600
@MainActor func projects(_ v: ProjectView, _ boards: [ProjectBoard] = [book, shop, trail], page: Int = 0, _ change: (inout ProjectsPanel) -> Void = { _ in }) -> GlassesSnapshot {
  var s = snap(.projects(v), page: page, code: panel), p = ProjectsPanel(boards: boards)
  change(&p)
  s.projects = p
  return s
}
var home = projects(.all)
home.screen = .home
write("110-projects-home", "Home, with projects that need them", home)
var moreHome = home
moreHome.screen = .more
moreHome.place = "Defaults"
write("110b-more", "Everything that isn't a project", moreHome)
let many = (1...6).map { ProjectBoard(id: "p\($0)", name: ["Photo Book", "Shop Checkout", "Trail Map", "Kitchen Timer", "Garden Planner", "Choir Songs"][$0 - 1], threads: [thread("t\($0)", "Louder alarm", .working)]) }
var manyHome = moreHome
manyHome.projects?.boards = many
write("110d-more-many", "And the projects that don't fit on Home", manyHome)
var asleepHome = home
asleepHome.projects?.offline = true
asleepHome.code?.offline = true
write("110c-projects-home-asleep", "While the computer sleeps", asleepHome)
write("111-projects", "Every project, with a dot for each thread", projects(.all))
write("111b-projects-none", "Before any of them reported in", projects(.all, []))
write("112-project", "A project: what each of its threads is doing", projects(.one("book")))
write("112b-project-two", "With two threads", projects(.one("shop")))
write("112c-project-one", "With one, and nothing it needs", projects(.one("solo"), [ProjectBoard(id: "solo", name: "Kitchen Timer", threads: [thread("s", "Louder alarm", .landing) { $0.pull = .init(url: "", number: 7, checks: .running) }])]))
write("112d-project-ideas", "It suggests threads", projects(.one("book"), [photoBook([upload, preview]) { $0.ideas = [.init(title: "Page numbers in the index", note: "Small, about one file"), .init(title: "Fonts for the back cover", note: "Needs the new font files"), .init(title: "Test with 200 photos", note: "Finds out where it gets slow")] }]))
write("112e-project-resting", "Waiting for the plan's limit", projects(.one("book"), [photoBook([thread("1", "Cover shows the wrong day", .resting) { $0.until = Date() + 7200 }, thread("2", "Print preview", .resting) { $0.until = Date() + 7200 }, thread("3", "Photo on the back cover", .resting) { $0.until = Date() + 7200 }])]))
write("112f-project-empty", "Without threads", projects(.one("book"), [photoBook([], says: "Hi! What should we build?")]))
write("112g-project-lead-asks", "The orchestrator asks something", projects(.one("book"), [photoBook([upload, preview]) { $0.lead.state = .needs; $0.lead.ask = .init(id: "l", text: "Should I start with the cover or the index?") }]))
write("112h-project-more", "Six threads, and three of them wait", projects(.one("book"), [photoBook([cover, thread("a", "Move sign-in to passkeys", .needs) { $0.ask = shopKey.ask }, stoppedOne, upload, preview, thread("b", "Rest", .resting)])]))
var longName = photoBook([cover, upload, preview, thread("a", "Move sign-in to passkeys", .needs) { $0.ask = shopKey.ask }, stoppedOne])
longName.name = "Family Photo Albums"
write("112i-project-long-name", "A long name has the line to itself", projects(.one("book"), [longName]))
longName.threads.removeLast(2)
write("112j-project-long-name-short", "And its button too, where there's room", projects(.one("book"), [longName]))
write("114-thread", "A thread at work", projects(.thread(ProjectSpot("book", "preview")), [photoBook([cover, upload, preview]) { $0.told = [.init(from: ProjectBoard.lead, to: "preview", text: "Pages are 8 by 10 inches now.")] }]))
write("114b-thread-steps", "The same without news from the orchestrator", projects(.thread(ProjectSpot("book", "preview"))))
write("115-thread-asks", "A question", projects(.ask(ProjectSpot("book", "cover"))))
write("115b-lead-asks", "The orchestrator's own question", projects(.ask(ProjectSpot("book")), [photoBook([upload]) { $0.lead.state = .needs; $0.lead.ask = .init(id: "l", text: "The print shop changed its paper sizes. I can fit the photos to the new pages, or keep the old size and leave a white edge. What would you like?") }]))
let bigAsk = ProjectThread.Ask(id: "q2", text: "The old photos are smaller than a page of the book. Should I make them bigger, put four of them on a page, or leave them out and tell you which ones?",
  options: ["Make them bigger with the new tool", "Put four of them on one page", "Leave them out and make a list of all of them", "Ask me about each one"],
  notes: ["They look a little soft, and it takes an hour.", "The book gets 6 pages shorter.", "You can add them again later.", ""], best: 0, at: Date() - 120)
@MainActor func asking(_ page: Int, _ a: ProjectThread.Ask) -> GlassesSnapshot { projects(.ask(ProjectSpot("book", "cover")), [photoBook([thread("cover", "Cover shows the wrong day", .needs) { $0.ask = a }])], page: page) }
write("115c-thread-asks-long", "A long question comes first", asking(0, bigAsk))
write("115d-thread-asks-choices", "and all of its choices after it", asking(1, bigAsk))
write("115e-thread-asks-notes", "What follows from each choice", asking(0, .init(id: "q3", text: "Sharpen the small photos, or leave them out?", options: ["Sharpen them", "Leave them out"], notes: ["They look better, and it takes a minute longer.", "The book gets shorter."], best: 0, at: Date() - 60)))
let wordy = ProjectThread.Ask(id: "q4", text: "Should the new shop go to https://staging.example.com first, or straight to https://www.example.com/shop?", options: ["To the test address, so you can look at it on your phone first", "Straight to the shop, because the old one is broken anyway", "To the shop at night, when almost nobody is there", "Wait with it until the photos are in"])
write("115f-thread-asks-wordy", "Four long choices take two pages", asking(1, wordy))
write("115g-thread-asks-wordy-end", "and the last of them has its own", asking(2, wordy))
write("115h-thread-asks-address", "An address in a question is short, and still there", asking(0, wordy))
write("116-thread-approval", "A yes or no", projects(.ask(ProjectSpot("shop", "keys"))))
write("116b-thread-approval-long", "All of it has to be read", projects(.ask(ProjectSpot("shop", "keys")), [ProjectBoard(id: "shop", name: "Shop Checkout", threads: [thread("keys", "Move sign-in to passkeys", .needs) { $0.ask = .init(id: "p1", text: "Write server/passkeys.ts", tool: "Write", detail: (["server/passkeys.ts"] + (1...14).map { "export const step\($0) = \"does part \($0) of the work\"" }).joined(separator: "\n")) }])]))
let delete = ProjectThread.Ask(id: "p2", text: "Delete the artifact “Trip plan”", at: Date() - 60, tool: "mcp__claude-artifacts__delete_artifact", detail: "slug: 0f3a8b11\nartifact_title: Trip plan")
@MainActor func wanting(_ a: ProjectThread.Ask, late: Bool = false) -> GlassesSnapshot { projects(.ask(ProjectSpot("book", "trip")), [photoBook([thread("trip", "Clean up old pages", .needs) { $0.ask = a; $0.ask?.late = late }])]) }
write("116c-thread-approval-tool", "What it wants, in plain words", wanting(delete))
write("116d-thread-approval-late", "Only the Claude app can take this yes", wanting(delete, late: true))
write("116e-thread-blocked", "It waits, and nobody says for what", wanting(.init(id: "blocked-trip", text: "It's waiting for you in the Claude app. It can't say here what for."), late: true))
let captioned = thread("captions", "Photo captions", .finished) { $0.said = [.init(you: false, text: "Every photo has its caption now, also the old ones.")] }
write("113-threads", "The ones with nothing to do", projects(.threads("book"), [photoBook([cover, preview, captioned, thread("font", "Fix the title font", .finished), thread("index", "Page numbers in the index", .done) { $0.pull = .init(url: "", number: 46, state: .merged) }])]))
write("113b-threads-finished", "Finished ones ask for nothing", projects(.threads("book"), [photoBook([cover, captioned, thread("font", "Fix the title font", .finished), preview])]))
write("117c-thread-finished", "Finished, with nothing to do", projects(.thread(ProjectSpot("book", "captions")), [photoBook([captioned])]))
write("117-thread-review", "Ready for review", projects(.thread(ProjectSpot("book", "upload"))) { $0.merging = true })
write("118-thread-merge", "Merging asks once more", projects(.merge(ProjectSpot("book", "upload"))))
write("119-thread-landing", "After the yes", projects(.thread(ProjectSpot("book", "share")), [photoBook([thread("share", "Share a book by link", .landing) { $0.pull = .init(url: "", number: 49, checks: .running) }])]))
let stopped = thread("share", "Share a book by link", .needs) { $0.stopped = "Claude has no access to the photo-share repository on GitHub." }
write("120-thread-stopped", "It stopped, and why", projects(.thread(ProjectSpot("book", "share")), [photoBook([stopped, upload])]))
let access = "Claude has no access to the photo-share repository on GitHub, so it can't open a pull request there. Open github.com/apps/claude, choose Configure, and add the repository. Then say “try again”, and the thread goes on where it stopped. Nothing it did so far is lost."
write("120b-thread-stopped-long", "And what to do about it", projects(.thread(ProjectSpot("book", "share")), [photoBook([thread("share", "Share a book by link", .needs) { $0.stopped = access }])]))
let failing = thread("share", "Share a book by link", .review) { $0.pull = .init(url: "https://github.com/example/photo-book/pull/12", number: 12, checks: .failed, files: 6); $0.said = [.init(you: false, text: "You can share an album now. Have a look: https://github.com/example/photo-book/pull/12")] }
write("117b-thread-review-failed", "Nothing to merge while a check fails", projects(.thread(ProjectSpot("book", "share")), [photoBook([failing])]) { $0.merging = true })
write("118b-thread-merge-failed", "A check failed in the meantime", projects(.merge(ProjectSpot("book", "share")), [photoBook([failing])]))
write("121-ideas", "Suggested threads", projects(.ideas("book"), [photoBook([upload]) { $0.ideas = [.init(title: "Page numbers in the index", note: "Small, about one file"), .init(title: "Fonts for the back cover", note: "Needs the new font files"), .init(title: "Test with 200 photos", note: "Finds out where it gets slow")] }]))
write("122-catch-up", "Everything that waits, one at a time", projects(.catchUp))
write("123-moment", "The moment a thread needs them", projects(.moment(ProjectSpot("book", "cover"))))
write("123b-moment-yes", "The same for a yes or no", projects(.moment(ProjectSpot("shop", "keys"))))
let back = thread("back", "Photo on the back cover", .working)
let since = Date() - 60
let after = photoBook([cover, upload, preview, back], says: "Print preview does the page numbers too.") { $0.told = [.init(from: ProjectBoard.lead, to: "preview", text: "Make the page numbers bigger.")] }
let words = "Put a photo on the back cover too, and make the page numbers bigger."
write("124-told", "What the project made of it", projects(.told(ProjectSpot("book")), [after]) { $0.told = ToldPanel(spot: ProjectSpot("book"), text: words, at: since, sending: false, answer: ProjectAnswer(from: book, to: after)) })
write("124b-told-sending", "On its way", projects(.told(ProjectSpot("book"))) { $0.told = ToldPanel(spot: ProjectSpot("book"), text: words) })
write("124c-told-thread", "A thread that's in the middle of something", projects(.told(ProjectSpot("book", "preview"))) { $0.told = ToldPanel(spot: ProjectSpot("book", "preview"), text: "Show two pages side by side, like an open book.", sending: false, later: true) })
write("124d-told-silent", "Its answer can't come here", projects(.told(ProjectSpot("book", "font")), [photoBook([thread("font", "Fix the title font", .working) { $0.silent = true }])]) { $0.told = ToldPanel(spot: ProjectSpot("book", "font"), text: "Do the back cover too.", sending: false) })
write("125-need-me", "Need me?", projects(.told(ProjectSpot("book", "preview"))) { $0.told = ToldPanel(spot: ProjectSpot("book", "preview"), text: "Do you need anything from me?", sending: false, later: true, needMe: true) })
write("126-which", "More than one has that name", projects(.which) { $0.choices = [ProjectSpot("book"), ProjectSpot("book", "preview"), ProjectSpot("book", "upload")] })
var saying = projects(.one("book"))
saying.screen = .listening
saying.draft = Draft(intent: .project(ProjectSpot("book"), name: "Photo Book"), words: "Put a photo on the back cover too, and make the page numbers bigger. They're hard to read in print.")
write("127-tell-project", "To the orchestrator", saying)
saying.draft = Draft(intent: .project(ProjectSpot("book", "preview"), name: "Print preview"), words: "Show two pages side by side, like an open book.")
write("127b-tell-thread", "To one thread", saying)
// The bell: a number for what needs them, a dot for other news, and one list of it all.
let noon = Date(timeIntervalSince1970: Double(Int(Date().timeIntervalSince1970) / 86400) * 86400 + 72840)
@MainActor func notice(_ id: String, _ kind: Notice.Kind, _ title: String, _ minutes: Double, line: String? = nil) -> Notice { Notice(id, kind, from: .run(id), title: title, line: line, at: noon - minutes * 60) }
let keysNotice = notice("keys", .approval, "Move sign-in to passkeys", 0, line: "Add a column for passkeys, only on the test server?"), coverNotice = notice("cover", .question, "Cover shows the wrong day", 3, line: "Which day should the cover show?"), packing = notice("packing", .failed, "Packing list for Lisbon", 22)
let slidesNotice = notice("slides", .done, "Slides for the trip", 42, line: "Done, 1 file"), trailsNotice = notice("trails", .review, "Shorter trail names", 94), callSam = notice("sam", .reminder, "Call Sam", 194)
@MainActor func bell(_ all: [Notice], seen: [String] = [], on s: GlassesSnapshot, page: Int = 0) -> GlassesSnapshot {
  var s = s, b = NoticeBook()
  b.take(all, at: noon)
  b.open { seen.contains($0.id) }
  s.bell = b
  s.page = page
  s.now = noon + 120
  return s
}
let bellful = [keysNotice, coverNotice, packing, slidesNotice, trailsNotice, callSam]
write("130-bell-home", "The bell counts what needs you", bell(bellful, on: home))
write("130a-bell-home-one", "One alone says what it wants", bell([keysNotice], on: home))
write("130b-bell-home-news", "Only news is a dot, and no number", bell([slidesNotice], on: home))
write("130c-bell-home-seen", "Nothing new, and the way to the list stays", bell([slidesNotice], seen: ["slides"], on: home))
var busyHome = home
busyHome.runs = [RunSummary(id: "r2", title: "Research the best carry-on bag", feed: research)]
write("130d-bell-home-busy", "With a job going on, there's just room for it", bell(bellful, on: busyHome))
busyHome.hint = "“Research the best carry-on bag” didn't start. Your Mac isn't answering, so try it again later."
write("130e-bell-home-hint", "And with something to say on top", bell(bellful, on: busyHome))
write("131-notices", "Everything on one list, what needs you first", bell(bellful, seen: ["packing"], on: snap(.notices)))
write("131b-notices-2", "The rest of the news", bell(bellful, seen: ["packing", "sam"], on: snap(.notices), page: 1))
write("131c-notices-none", "Nothing needs you", bell([slidesNotice, trailsNotice, callSam], seen: ["trails", "sam"], on: snap(.notices)))
write("131d-notices-empty", "Before there was anything", snap(.notices))
var fromBell = projects(.ask(ProjectSpot("shop", "keys")))
fromBell.fromBell = true
fromBell.nth = "1 of 3"
fromBell.goesOn = true
write("132-catch-up-yes", "One after the other: a yes or no", bell(bellful, on: fromBell))
fromBell.screen = .projects(.ask(ProjectSpot("book", "cover")))
fromBell.nth = "2 of 3"
write("132b-catch-up-question", "then a question", bell(bellful, on: fromBell))
var nextUp = snap(.approval("c1"), runs: [RunSummary(id: "c1", title: "Shop Checkout: Move sign-in to passkeys", feed: codeAsking, mode: .code)], code: panel)
nextUp.fromBell = true
nextUp.nth = "2 of 3"
nextUp.hint = "Allowed. This is the next one."
write("132d-catch-up-next", "The next one still says whose it is", bell(bellful, on: nextUp))
// As much as there can be under it, with a page that's full.
let cut = String(repeating: exact + "\n", count: 3) + "… 40 more lines not shown"
var tooLong = codeWorking; tooLong.apply(.approval(Approval(id: "cut", tool: "Bash", summary: exact, action: "Run a command", code: cut)))
nextUp.runs = [RunSummary(id: "c1", title: "Shop Checkout: Move sign-in to passkeys and keep the old one", feed: tooLong, mode: .code)]
write("132e-catch-up-warning", "And that it doesn't show all of it", bell(bellful, on: nextUp))
nextUp.screen = .alert
nextUp.hint = "There's more to read. Say “Claude, next”, then allow it."
nextUp.alert = Attention(id: "a3", kind: .approval, sessionId: "demo-3", title: "Ship the auth fix, and look at the logs after", project: "shop-api", text: cut, requestId: "r3")
write("132f-catch-up-terminal", "The same for a session at the desk", bell(bellful, on: nextUp))
nextUp.hint = "I can't talk right now. The network connection was lost, and it's not known when it comes back."
write("132g-catch-up-long-hint", "Whatever else there is to say, the top stays", bell(bellful, on: nextUp))
nextUp.alert = Attention(id: "a4", kind: .approval, sessionId: "demo-3", title: "Ship the auth fix, and look at the logs after", project: "shop-api", text: String(repeating: exact + "\n", count: 3), requestId: "r4")
write("132h-catch-up-long-hint", "And without the warning", bell(bellful, on: nextUp))
var halfway = projects(.thread(ProjectSpot("book", "share")), [photoBook([stopped, upload])])
halfway.fromBell = true
write("132c-catch-up-stopped", "and a thread that stopped", bell(bellful, on: halfway))
var broke = snap(.failed("packing"))
broke.failed = FailedJob(id: "packing", title: "Packing list for Lisbon", from: "Agents", why: "The weather site didn't answer, so the list has no clothes for rain yet.", at: noon + 100)
write("133-failed", "A job didn't finish, and you're free", bell(bellful, on: broke))
broke.fromBell = true
broke.nth = "3 of 3"
write("133b-failed-bell", "The same, from the list", bell(bellful, on: broke))
broke.failed?.title = "Compare the prices of all the trains from Lisbon to Porto and back"
broke.failed?.why = "The agent hit repeated errors. It had looked at four of the seven train companies, and the prices of the others didn't load, so the table has only half of what you asked for. The part that's there is right."
broke.failed?.canRetry = false
broke.fromBell = false
broke.nth = nil
write("133c-failed-long", "A lot to say about it", bell(bellful, on: broke))
broke.failed?.hears = false
write("133e-failed-gone", "Its session is gone, so there's nothing to say to it", bell(bellful, on: broke))
broke.failed?.hears = true
broke.largeText = true
write("133d-failed-large", "With bigger words", bell(bellful, on: broke))
var reading = snap(.chat, prompt: "Will it rain in Lisbon next week?", chat: feed([.phase(.done, "Done"), .text("**Rain on Tuesday, then dry.** Around 64° most days, and cooler by the water in the evening."), .done(stopReason: "end_turn", elapsedMs: 4000)]))
reading.handsFree = true
write("134-bell-reading", "You're reading, so only the bell changes", bell(bellful, on: reading))
write("134b-bell-reading-long", "Beside the short version", bell(bellful, on: snap(.chat, prompt: "Explain how a heat pump works", chat: long)))
write("134c-bell-reading-page", "And beside every page", bell([slidesNotice], on: snap(.full(nil), prompt: "Explain how a heat pump works", chat: long, page: 1)))
var slidesDone = Feed(phase: .done, phaseLabel: "Done")
slidesDone.apply(.text("**Nine slides, ready to show.** One for each day, with the trains and the hotel at the end. The ferry times are from last summer, so check those."))
slidesDone.apply(.done(stopReason: "end_turn", elapsedMs: 480_000))
var opened = snap(.run("slides"), runs: [RunSummary(id: "slides", title: "Slides for the trip", feed: slidesDone, files: ["Lisbon trip.pptx"])])
opened.fromBell = true
write("135-opened", "Opened from the list, and back to it", bell(bellful, on: opened))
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
// Only these, to look at one part quickly.
if let only = ProcessInfo.processInfo.environment["ONLY"], !only.isEmpty { scenes = scenes.filter { $0.0.range(of: only, options: .regularExpression) != nil } }
try! scenes.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n").write(toFile: "\(out)/scenes.tsv", atomically: true, encoding: .utf8)
print("wrote \(scenes.count) scenes")
