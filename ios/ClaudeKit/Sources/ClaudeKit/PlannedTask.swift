import Foundation

// A task is settled before anything runs. Claude asks a couple of questions, writes a plan, and changes it until the wearer
// says yes and where it should run. This is where such a task stands; `TaskPlanner` does the thinking.

/// Something Claude asked before it wrote the plan.
public struct Asked: Codable, Sendable, Equatable {
  public var text: String
  public var options: [String]
  /// Nil until they've answered. Empty when they left it to Claude.
  public var answer: String?
  /// Which look a deck or a document gets. The app knows those itself.
  public var aboutBrand: Bool
  public init(_ text: String, options: [String] = [], answer: String? = nil, aboutBrand: Bool = false) {
    self.text = text
    self.options = options
    self.answer = answer
    self.aboutBrand = aboutBrand
  }
}

/// What will be done, in a few steps they can say yes to.
public struct TaskPlan: Codable, Sendable, Equatable {
  public var title: String
  public var steps: [String]
  /// What they'll have at the end.
  public var result: String?
  /// The one thing to know before saying yes.
  public var note: String?
  /// Set when it was written without a look at their project, although it's about one.
  public var unread: String?
  public init(title: String, steps: [String], result: String? = nil, note: String? = nil, unread: String? = nil) {
    self.title = title
    self.steps = steps
    self.result = result
    self.note = note
    self.unread = unread
  }

  /// What goes under the steps. That nobody looked at the project comes first.
  public var worthKnowing: String? {
    let all = [unread, note].compactMap { $0 }.filter { !$0.isEmpty }
    return all.isEmpty ? nil : all.joined(separator: " ")
  }
}

public struct PlannedTask: Codable, Sendable, Equatable, Identifiable {
  public enum Kind: Codable, Sendable, Equatable {
    /// Work on a project or on the files on their computer, for Claude Code.
    case code
    /// Research, slides, a document and so on.
    case job(Handoff)
  }

  public enum Stage: String, Codable, Sendable {
    /// Working out what to ask.
    case thinking
    case asking
    /// Writing the plan, or a new one after a change.
    case planning
    /// The plan is up, and it's their turn. Only a yes to this very plan starts anything.
    case ready
    case starting
    /// They said yes, and it waits for their computer.
    case queued
  }

  public let id: String
  /// Exactly what they said.
  public let words: String
  public let kind: Kind
  public let at: Date
  /// What it's called on a list.
  public var title: String
  public var project: String?
  /// The session that's open in that project, which it goes to.
  public var session: String?
  /// The computer that session is on, by its id.
  public var sessionOn: String?
  /// They said where: "on my Mac", or "in the cloud".
  public var place: Place?
  /// Given to an agent, though it's about a project and Claude Code does it.
  public var handed = false
  /// Notes from a meeting that go along.
  public var notes: String?
  public private(set) var stage = Stage.thinking
  public private(set) var asked: [Asked] = []
  public private(set) var plan: TaskPlan?
  /// What they wanted different, in order.
  public private(set) var changes: [String] = []
  /// How many of those the plan has in it.
  public private(set) var planHas = 0
  /// Why there's no plan, or why it didn't start.
  public private(set) var problem: String?
  /// The computer it waits for: to start, or to think about it at all when nothing else can.
  public private(set) var waitsFor: String?
  /// Goes up whenever there's something new to think about or to look at. An answer that was thought up for an earlier
  /// turn is dropped, and a yes only counts for the plan it was said to.
  public private(set) var turn = 0

  public init(_ words: String, kind: Kind, title: String? = nil, project: String? = nil, session: String? = nil, on sessionOn: String? = nil, place: Place? = nil,
              id: String = "plan-\(UUID().uuidString)", at: Date = Date()) {
    self.id = id
    self.words = words
    self.kind = kind
    self.at = at
    self.title = title ?? titleFor(words)
    self.project = project
    self.session = session
    self.sessionOn = session == nil ? nil : sessionOn
    self.place = place
  }

  /// The question that's up, and which one it is.
  public var question: (asked: Asked, number: Int)? {
    guard stage == .asking, let i = asked.firstIndex(where: { $0.answer == nil }) else { return nil }
    return (asked[i], i + 1)
  }

  /// It's their turn: a question or a plan is waiting.
  public var needsYou: Bool { stage == .asking || stage == .ready }
  /// Claude's busy with it.
  public var isThinking: Bool { (stage == .thinking || stage == .planning) && waitsFor == nil }
  /// Nobody can think about it until their computer is back.
  public var isParked: Bool { (stage == .thinking || stage == .planning) && waitsFor != nil }

  // MARK: What happens to it

  /// What Claude wants to know. Nothing to ask goes straight on to the plan.
  public mutating func ask(_ questions: [Asked], for turn: Int) {
    guard stage == .thinking, turn == self.turn else { return }
    asked = questions
    stage = questions.contains { $0.answer == nil } ? .asking : .planning
    self.turn += 1
  }

  /// The answer to the question that's up. Empty leaves it to Claude.
  public mutating func answer(_ text: String, to question: String) {
    guard stage == .asking, let i = asked.firstIndex(where: { $0.answer == nil }), asked[i].text == question else { return }
    asked[i].answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !asked.contains(where: { $0.answer == nil }) { stage = .planning }
    turn += 1
  }

  /// "Skip the questions": on to the plan with what there is.
  public mutating func skip() {
    guard stage == .thinking || stage == .asking else { return }
    for i in asked.indices where asked[i].answer == nil { asked[i].answer = "" }
    stage = .planning
    waitsFor = nil
    turn += 1
  }

  public mutating func planned(_ p: TaskPlan, for turn: Int) {
    guard stage == .planning, turn == self.turn else { return }
    plan = p
    planHas = changes.count
    if !p.title.isEmpty { title = p.title }
    problem = nil
    stage = .ready
    self.turn += 1
  }

  /// Without a new plan there's still what they asked for, and the plan from before.
  public mutating func couldntPlan(_ why: String, for turn: Int) {
    guard stage == .planning, turn == self.turn else { return }
    problem = why
    stage = .ready
    self.turn += 1
  }

  /// Their computer sleeps and there's no key, so the questions and the plan wait for it.
  public mutating func park(until computer: String, for turn: Int) {
    guard isThinking, turn == self.turn else { return }
    waitsFor = computer
    self.turn += 1
  }

  /// It's back, so Claude can go on with it.
  public mutating func unpark() {
    guard isParked else { return }
    waitsFor = nil
    turn += 1
  }

  /// Something should be different. It gets a new plan, and needs a new yes, also when it was already waiting to start.
  public mutating func change(_ text: String) {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, [.asking, .planning, .ready, .queued].contains(stage) else { return }
    for i in asked.indices where asked[i].answer == nil { asked[i].answer = "" }
    changes.append(t)
    replan()
  }

  /// Writes the plan again, after it didn't work.
  public mutating func replan() {
    guard [.asking, .planning, .ready, .queued].contains(stage) else { return }
    problem = nil
    waitsFor = nil
    stage = .planning
    turn += 1
  }

  /// Somewhere else, which isn't a yes yet. One that was in the queue leaves it, or it would still start where it was going.
  public mutating func move(to place: Place) {
    self.place = place
    guard stage == .queued else { return }
    stage = .ready
    waitsFor = nil
    turn += 1
  }

  /// The session it goes to on this computer. On another one it starts a new session.
  public func session(on computer: String) -> String? { sessionOn == computer ? session : nil }

  /// The session it was for is gone, so from here on it would start a new one.
  public mutating func loseSession() { session = nil }

  /// Their yes to the plan of this `turn`. It's the only way anything starts. False when it was for another plan, or there's none up.
  /// One that's in the queue already has their yes, and can still go somewhere that doesn't make them wait.
  public mutating func approve(turn seen: Int, _ spot: Spot) -> Bool {
    guard stage == .ready || stage == .queued && spot.kind != .queue, seen == turn else { return false }
    problem = nil
    waitsFor = spot.kind == .queue ? spot.target : nil
    stage = spot.kind == .queue ? .queued : .starting
    turn += 1
    return true
  }

  /// Its computer is back, and they'd already said yes.
  public mutating func release() -> Bool {
    guard stage == .queued else { return false }
    stage = .starting
    turn += 1
    return true
  }

  /// It didn't start. Nothing is lost: it's back where it was, and says why.
  public mutating func couldntStart(_ why: String, wait: Bool = false) {
    guard stage == .starting else { return }
    problem = why
    stage = wait && waitsFor != nil ? .queued : .ready
    if stage == .ready { waitsFor = nil }
    turn += 1
  }

  /// The app was closed. What Claude was thinking about it thinks about again, but nothing starts twice.
  /// A question or a plan that was up is still the same one, so an answer from its notification counts.
  public mutating func reopened() {
    guard stage == .starting else { return }
    problem = "Claude closed while this was starting. Check your jobs before you start it again."
    stage = .ready
    waitsFor = nil
    turn += 1
  }

  // MARK: What the one who does it is told

  /// What they answered, one line each.
  var answers: [String] {
    asked.compactMap { a in a.answer.flatMap { $0.isEmpty || a.aboutBrand ? nil : "\(a.text) \($0)" } }
  }

  /// Which look they chose, if that was asked. Empty when they left it open.
  public var brandAnswer: String? { asked.first { $0.aboutBrand }?.answer }

  /// Their own words, what they answered, and the plan they said yes to.
  public var told: String {
    var out = [words]
    if !answers.isEmpty { out.append("I was asked a few things before this started:\n" + answers.map { "- \($0)" }.joined(separator: "\n")) }
    if let plan, !plan.steps.isEmpty {
      var lines = ["I've agreed to this plan:"] + plan.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
      if let r = plan.result, !r.isEmpty { lines.append("At the end there should be: \(r)") }
      out.append(lines.joined(separator: "\n"))
    }
    // The plan may have these only in its note, or not at all.
    let agreed = plan == nil ? [] : Array(changes.prefix(planHas))
    if !agreed.isEmpty { out.append("I asked for this on the way to the plan, and it still counts. If two don't go together, the last one does:\n" + agreed.map { "- \($0)" }.joined(separator: "\n")) }
    // Said after the last plan was written, so it isn't in there.
    let more = plan == nil ? changes : Array(changes.dropFirst(planHas))
    if !more.isEmpty { out.append((plan == nil ? "Also:" : "I also want this, which isn't in the plan yet:") + "\n" + more.map { "- \($0)" }.joined(separator: "\n")) }
    if plan != nil { out.append("Follow the plan. If something turns out to need a different one, ask me first.") }
    return out.joined(separator: "\n\n")
  }
}

// MARK: - Where it can run

/// A place for a task to run, as one of the buttons under the plan.
public struct Spot: Codable, Sendable, Equatable, Identifiable {
  public enum Kind: String, Codable, Sendable { case computer, cloud, queue }
  public var kind: Kind
  /// The computer or the coding agent, by its id. Nil for a cloud that needs none of those.
  public var target: String?
  /// What it's called: "My Mac".
  public var name: String
  /// Who pays, and what's different there.
  public var detail: String
  /// The GitHub repo it works in there, for a coding agent.
  public var repo: String?
  public var id: String { "\(kind.rawValue):\(target ?? "")" }
  public init(_ kind: Kind, target: String? = nil, name: String, detail: String, repo: String? = nil) {
    self.kind = kind
    self.target = target
    self.name = name
    self.detail = detail
    self.repo = repo
  }
}

/// What there is to run a task on right now.
public struct Around: Sendable, Equatable {
  public struct Computer: Sendable, Equatable {
    public var id: String, name: String, awake: Bool
    public init(id: String, name: String, awake: Bool) { self.id = id; self.name = name; self.awake = awake }
  }
  /// A coding agent on their API key, which works from GitHub.
  public struct Coder: Sendable, Equatable {
    public var id: String, name: String, repos: [String]
    public init(id: String, name: String, repos: [String]) { self.id = id; self.name = name; self.repos = repos }
  }
  /// Their own machines, the one they use first.
  public var computers: [Computer]
  public var coders: [Coder]
  /// There's an API key, and it may be used today.
  public var key: Bool
  /// They've put everything on Remote, or this kind of work.
  public var remoteFirst: Bool
  public init(computers: [Computer], coders: [Coder] = [], key: Bool, remoteFirst: Bool = false) {
    self.computers = computers
    self.coders = coders
    self.key = key
    self.remoteFirst = remoteFirst
  }
}

extension Around {
  /// Where this task can run, the likeliest first. A computer that's asleep can still get it later, and that's always said.
  public func spots(for task: PlannedTask) -> [Spot] {
    let up = computers.first { $0.awake }
    var here: [Spot] = [], away: [Spot] = []
    if let up {
      here.append(Spot(.computer, target: up.id, name: up.name, detail: task.session(on: up.id) != nil ? "In the session that's open there" : "On your Claude plan"))
    } else if let mac = computers.first {
      here.append(Spot(.queue, target: mac.id, name: mac.name, detail: "Starts when \(mac.name) is back"))
    }
    switch task.kind {
    case .job:
      if key { away.append(Spot(.cloud, name: "Cloud", detail: up == nil && !computers.isEmpty ? "Now, with your API key" : "With your API key")) }
    case .code:
      if let (coder, repo) = coder(for: task), up == nil || remoteFirst {
        // They didn't name one, so they have to be able to see which it is.
        let which = task.project == nil ? repo.map { ", in \(shortName($0))" } ?? "" : ""
        away.append(Spot(.cloud, target: coder.id, name: coder.name, detail: (task.session(on: coder.id) != nil ? "In the same session, with your API key" : up == nil && !computers.isEmpty ? "Now, with your API key" : "With your API key") + which, repo: repo))
      }
      // Claude Code's own cloud is started from the computer. It takes the project from GitHub, and stays on the plan.
      else if let up { away.append(Spot(.cloud, target: up.id, name: "Cloud", detail: "Keeps going when \(up.name) sleeps")) }
      // Nothing of theirs is needed, so any agent will do.
      else if key, task.project == nil, !computers.isEmpty { away.append(Spot(.cloud, name: "Cloud", detail: "Now, but it can't see your files")) }
    }
    let cloudFirst = task.place.map { $0 == .remote } ?? remoteFirst
    return cloudFirst ? away + here : here + away
  }

  /// The coding agent that has this project, and what the project is called there.
  private func coder(for task: PlannedTask) -> (Coder, repo: String?)? {
    guard key else { return nil }
    // It goes on where it was.
    if let c = coders.first(where: { task.session(on: $0.id) != nil }) { return (c, nil) }
    for c in coders {
      let repo = if let project = task.project { sameProject(project, in: c.repos) } else { namedProject(task.words, from: c.repos) }
      if let repo { return (c, repo) }
    }
    guard task.project == nil, computers.isEmpty || remoteFirst else { return nil }
    return coders.first.map { ($0, $0.repos.first) }
  }

  /// Why there's no choice, when that isn't plain: only their computer has the project.
  public func onlyThere(_ task: PlannedTask) -> String? {
    guard task.kind == .code, computers.first(where: \.awake) == nil, let mac = computers.first, spots(for: task).count == 1 else { return nil }
    return "Only \(mac.name) has \(task.project ?? "those files"), so this waits for it."
  }
}

extension [Spot] {
  /// The place they mean by "go ahead", "on my Mac", "in the cloud" or "queue it". Without one there's something to tell them.
  public func pick(_ kind: Spot.Kind?) -> (spot: Spot?, hint: String?) {
    guard let first else { return (nil, "There's nowhere to run this. Connect your Mac or add an API key on your iPhone.") }
    let queue = self.first { $0.kind == .queue }, cloud = self.first { $0.kind == .cloud }
    switch kind {
    case nil:
      // A plain yes can't tell waiting from the cloud, so that's theirs to say.
      if let queue, cloud != nil, first == queue { return (nil, "\(queue.name) is offline. Say “queue it” or “in the cloud”.") }
      return (first, nil)
    case .computer:
      if let here = self.first(where: { $0.kind == .computer }) { return (here, nil) }
      if let queue { return (nil, "\(queue.name) is offline. Say “queue it” and it starts when it's back.") }
      return (nil, "There's no computer connected. Say “in the cloud”.")
    case .cloud: return cloud.map { ($0, nil) } ?? (nil, "This can only run on \(first.name).")
    // It's awake, so there's nothing to wait for.
    case .queue: return (queue ?? self.first { $0.kind == .computer } ?? first, nil)
    }
  }
}

// MARK: - What they say to it

/// What someone says to a question or a plan that's up.
public enum PlanCommand: Sendable, Equatable {
  /// Yes to the plan, and where, if they said.
  case go(Spot.Kind?)
  case answer(String)
  /// Leaves the question, or all of them, to Claude.
  case skip(all: Bool)
  case change(String)
  /// Somewhere else, but not a yes yet: "switch it to the cloud".
  case move(Place)
  /// Listens for what should be different.
  case askWhat
  /// Not now. It's kept.
  case later
  /// Never mind the whole thing.
  case drop
}

extension VoiceRouter {
  /// Reads what's said while a plan or one of its questions is up. Nil when it's about something else.
  /// `question` has the answers to pick from; it's nil when the plan itself is up.
  public static func plan(_ said: String, question options: [String]?) -> PlanCommand? {
    let text = said.trimmingCharacters(in: .whitespacesAndNewlines), t = normalize(text), whole = plain(text)
    func has(_ p: String) -> Bool { whole.range(of: "^(\(p))$", options: .regularExpression) != nil }
    let please = "( please| now| then| claude)*"
    // One of the answers that are up is an answer, also when it's "Later" or "Stop".
    if let options, let exact = picked(said, from: options) { return .answer(exact) }
    if has("(no )?(never mind|nevermind|forget (it|this|that|about it)|cancel( it| this| that| the (task|plan|whole thing))?|drop (it|this|that|the (task|plan))|scrap (it|this|that|the plan)|throw it away|delete (it|this|the plan)|stop)\(please)") { return .drop }
    if has("(not now|later|not yet|maybe later|hold on|wait|keep it for later|save it for later)\(please)") { return .later }
    if let options {
      if has("(skip|skip (it|this|that|this one|that one)|next( question)?|pass|you decide|you choose|you pick|up to you|your call|(it )?doesn't matter|i don't (care|know|mind)|no idea|no preference|either( one)?|whatever( you think)?|not sure)\(please)") { return .skip(all: false) }
      if has("(skip (the|all( the| of the)?|your) questions|no( more)? questions|stop asking( questions)?|skip them( all)?|just (do it|start|go|make a plan|plan it|write the plan)|(go )?straight to the plan|that's enough questions)\(please)") { return .skip(all: true) }
      if isNewQuestion(t), text.hasSuffix("?") { return nil }
      return .answer(match(text, options))
    }
    // "Change it to…" is never a yes, whatever else is in it.
    let yes = "(yes|yeah|yep|ok|okay|sure|alright|perfect|great|good|sounds good|looks good|that works)"
    let go = "(go|go ahead|go for it|do it|do that|start|start it|start now|run it|run this|let's go|let's do it|approve|approved|approve it|approve the plan|i approve|build it|make it|make it so|kick it off|send it|ship it|get started|get going)"
    let mac = "(on|with|using) (my |the )?(mac|macbook|laptop|computer|desktop|local|machine)|locally|local|here"
    let cloud = "(in|on|with|using|to) (the )?(cloud|claude|cloth|remote)|remotely|remote"
    let queue = "queue( it| this)?( up)?|put it in the queue|add it to the queue|(wait|hold it|do it|start( it)?|run it) (for|until|till|when|once) (my |the )?(mac|macbook|laptop|computer|it)( is|'s)?( back| on| awake| up| online| ready)*|when (my |the )?(mac|macbook|laptop|computer|it)( is|'s)? (back|on|awake|up|online|ready)"
    let use = "(use|try|take|pick|choose)"
    let lead = "(\(yes)[, ]*)*(and |but |just )?(\(go)[, ]*)?(it |this |that )?"
    if has("(\(yes) )*(but )?(switch|move|change)( it| this| that)? (over )?to (the |my )?(cloud|cloth|remote)\(please)") { return .move(.remote) }
    if has("(\(yes) )*(but )?(switch|move|change)( it| this| that)? (over )?to (the |my )?(mac|macbook|laptop|computer|local)\(please)") { return .move(.local) }
    if has("\(lead)(\(queue))\(please)") { return .go(.queue) }
    if has("\(lead)((not (on|with) (my |the )?(mac|laptop|computer),? )?(\(cloud))|\(use) (the )?(cloud|cloth|remote))( instead)?\(please)") || has("(cloud|cloth|the cloud)( instead)?\(please)") { return .go(.cloud) }
    if has("\(lead)((not in the cloud,? )?(\(mac))|\(use) (my |the )?(mac|macbook|laptop|computer))( instead)?\(please)") || has("(my |the )?(mac|laptop|computer)( instead)?\(please)") { return .go(.computer) }
    if has("(\(yes) )*\(go)\(please)") || has("(\(yes) ?)+\(please)") || has("(i )?(like it|love it)|(that's|it's|this is) (good|great|perfect|fine|right|it)|(the )?plan('s| is| looks)? (good|great|fine|approved)( to me)?") { return .go(nil) }
    if has("no|nope|nah|change( it| this| that| something| the plan)?|make (a|some) changes?|i want (a|some) changes?|not (quite|like that|right)|that's (not right|wrong)|redo( it)?|try again|(edit|adjust|revise)( it| the plan)?|different") { return .askWhat }
    // Something that has nothing to do with it.
    if isNewQuestion(t) { return nil }
    return .change(text)
  }

  /// The answer they said, word for word.
  public static func picked(_ said: String, from options: [String]) -> String? {
    let text = said.trimmingCharacters(in: .whitespacesAndNewlines), t = normalize(text), whole = plain(text)
    return options.first { normalize($0) == t || plain($0) == whole }
  }

  /// "Claude, stop", said while Claude is talking: that's about the voice. It says nothing about the task Claude was reading out.
  public static func onlyHushes(_ said: String) -> Bool {
    plain(said).range(of: "^((ok|okay|no|oh) )*(stop|wait|pause|hold on|hang on|hush|shush|shh|enough|that's enough|stop (it|that|talking|reading|speaking))( (please|now|claude|there|a (second|moment|minute)))*$", options: .regularExpression) != nil
  }

  /// Anything can be a change to a plan, or an answer. But "set a timer" and "go home" mean the same as always.
  public static func means(_ route: VoiceCommand, ratherThan c: PlanCommand) -> Bool {
    let said: String
    switch c {
    case .change(let t), .answer(let t): said = t
    default: return false
    }
    return switch route {
    case .help, .showLast, .readAloud, .voice, .textSize, .remind, .cancelReminder, .reminderDone, .reminderAgain, .quiet, .newChat, .missed, .undo, .brief, .look,
         .switchTo, .switchPlace, .assistant, .home, .next, .back, .showAgents, .showCode, .nextSession, .openSession, .tellSession, .stopSession, .feedback,
         .project(.list), .project(.catchUp), .project(.open), .project(.needMe), .project(.stop): true
    // "In Photo Book, make it blue" can be about the plan. "Tell Photo Book to…" can't.
    case .project(.tell), .project(.which): plain(said).range(of: "^(please )?(tell|ask) ", options: .regularExpression) != nil
    default: false
    }
  }

  /// "Do it on my Mac", as part of a task: where they want it, if they said. "Make slides about working remotely" doesn't say,
  /// and what's less plain is for Claude to read.
  public static func place(in task: String) -> Place? {
    let t = " " + plain(task) + " "
    func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
    if has(#"(^| )(do|run|start|make|build) (this|it|that) ((on|in|with) (my|the) (mac|macbook|laptop|computer)|locally) "#) { return .local }
    if has(#"(^| )(do|run|start|make|build) (this|it|that) ((in|on) the (cloud|cloth)|remotely) "#) { return .remote }
    return nil
  }

  /// Only asking about a project ("what's left to do in Photo Book?"), so there's nothing to plan. When in doubt it's a task.
  public static func onlyAsks(_ task: String) -> Bool {
    let place = afterPlace(task), t = normalize(place?.rest ?? task)
    // After a place, "show me" may be what the app should do: "on launch, show me a welcome message".
    let say = switch place?.surely {
    case nil: "|tell me|show me|explain|describe|summarize|give me (a|an|the) (summary|overview|status|list|update)"
    case true?: "|(tell|show) me (what|what's|who|where|when|why|how|which|if|whether)|explain"
    case false?: ""
    }
    // "When I tap the logo nothing happens" and "have new users sign in first" aren't questions.
    let asks = t.range(of: "^(what|what's|who|who's|(when|where) (is|are|was|were|does|do|did|will|has|have|can|should)|when's|where's|why|how|how's|which|whose|is|are|was|were|does|do|did|has|have (you|we|they|i|there)\(say))\\b", options: .regularExpression) != nil
    // "How about adding a search?" asks for it.
    let wants = t.range(of: #"^(how about|what about|what if|what (i|we) (want|need)|why don't (you|we)|why not|do (it|this|that|the|a|some|my)\b|have (claude|an?|the|it)\b)"#, options: .regularExpression) != nil
    // So does "is it possible to add a search?"
    let able = t.replacingOccurrences(of: "^(is it possible|would it be possible|is there (a|any) way|are you able)( for (you|me|us))? to ", with: "", options: .regularExpression)
    // "Where it says Sign up it should say Join" tells what should be different. "What should we do next" asks.
    let should = t.range(of: #"\b(should|must|ought to|has to|needs? (to|work))\b"#, options: .regularExpression) != nil
      && t.range(of: #"^((what|which|who|when|where|why|how)( \w+)? (should|must|has to|needs? to)|does)\b"#, options: .regularExpression) == nil
    return asks && !wants && !should && !changes(task) && !changes(able)
  }

  /// What comes after "in the photo book project" or "in Photo Book," at the start, and whether it's surely a project. Nil without
  /// that, or when what looks like a name has something to do in it: "in the shop project add dark mode, is that possible?"
  private static func afterPlace(_ task: String) -> (rest: String, surely: Bool)? {
    let start = #"^\s*((um|uh|er|okay|ok|so|well|oh|hey|actually)\W+)*(in|for|on|inside) "#, name = #"([\w'’-]+ ){0,6}?[\w'’-]+"#
    for (end, surely) in [(#" (project|folder|repo|repository|directory|codebase|app)\b"#, true), ("[,;:]", false)] {
      guard let r = task.range(of: start + name + end, options: [.regularExpression, .caseInsensitive]) else { continue }
      // The last word is the name's own: "photo book".
      let words = task[r].split(separator: " ").dropLast(surely ? 2 : 1)
      return words.contains { changes(String($0)) } ? nil : (String(task[r.upperBound...]), surely)
    }
    return nil
  }

  /// Something would be made, changed or sent: "fix the login", or "tell me what's wrong and fix it". "Why does the build fail?" isn't.
  public static func changes(_ task: String) -> Bool {
    let does = "(fix|add|change|make|update|upgrade|remove|delete|build|write|create|refactor|rewrite|rename|move|install|commit|push|merge|deploy|publish|release|send|email|post|run|start|stop|restart|set|clean|replace|repair|resolve|improve|implement|convert|migrate|turn|test|do|clone|download|upload|copy|edit|revert|undo|reset|format|open|file|submit|book|order|buy|pay|put|save|draft|get rid of|let's)"
    // A pause starts something new, as "and" does.
    let t = normalize(task.replacingOccurrences(of: #"[,.;:?!]\s"#, with: " and ", options: .regularExpression))
    return t.range(of: "(^|\\b(and|then|also|so|or|but|please|you|just) )(please |just |then |also |maybe )*\(does)\\b(?! (you|i|we|they)\\b)", options: .regularExpression) != nil
  }
}
