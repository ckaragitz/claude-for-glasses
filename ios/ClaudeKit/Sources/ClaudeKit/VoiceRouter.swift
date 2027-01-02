import Foundation

// "Claude, …" turns into the right thing: an answer, an agent, code, a document.
// It runs on the phone, instantly. Anything it doesn't recognize is a question for Claude.

public enum VoiceCommand: Sendable, Equatable {
  /// Settles the approval that's on the display.
  case approve(Bool)
  /// Someone said "allow" while other people may be talking, or as the request changed, so it takes a tap instead.
  case confirmByTap
  /// They said "allow" with more of the request still to read.
  case readFirst
  /// What they can say.
  case help
  /// The last answer again.
  case showLast
  /// Reads all of what's up out loud.
  case readAloud
  /// Turns Claude's own voice on or off.
  case voice(Bool)
  case textSize(bigger: Bool)
  /// They asked about what's in front of them, but Look is off.
  case lookIsOff
  /// Assistant asked if it's still needed.
  case keepGoing
  /// Rings on the phone. Its `at` is nil when they didn't say when.
  case remind(Reminder.Parsed)
  case cancelReminder
  /// The one that's going off: put away, or again in ten minutes.
  case reminderDone, reminderAgain
  /// Yes or no to something the app offered.
  case offer(Bool)
  /// Hears nothing and shows nothing until the action button.
  case quiet
  /// Keeps the answer on the display in their notes.
  case saveAnswer
  case newChat
  /// What happened while the glasses were off.
  case missed
  /// Look at this, and remember it in a sentence. `hint` is what they called it, or empty.
  case rememberSeen(String)
  /// Where they are for now. Nil when they're home again.
  case away(String?)
  case remember(String)
  case todo(String)
  /// Forgets what they name, or the last thing remembered when it's empty.
  case forget(String)
  /// Takes back the last thing remembered, forgotten or finished.
  case undo
  case finished(String)
  case brief
  case answer(String)
  case ask(String)
  /// Take a photo. `question` is nil when they only said "look at this".
  case look(String?)
  case agent(task: String, name: String?)
  case code(String, cloud: Bool)
  /// Says something to the run that's on the display.
  case followUp(String)
  case switchTo(String)
  /// Everything on Remote (Claude's API) or Local (their own computer). Nil is each kind of work in its own place.
  case switchPlace(Place?)
  /// Turns Assistant on. `about` is what they're working on, if they said.
  case assistant(about: String?)
  /// Wraps Assistant up, optionally sending the result somewhere.
  case wrapUp(Handoff?)
  /// Adds a photo to what Assistant is following.
  case capture
  case nudge
  /// Makes a document or a deck.
  case make(Handoff, String)
  case stop, home, next, back
  case showAgents, showCode
  /// They're about to give Claude Code something longer, so listening doesn't end when they pause.
  case dictate
  /// Another view of the job or the answer that's up.
  case view(ProgressView)
  /// The next Claude Code session that needs them.
  case nextSession
  /// One session out of many, by what they called it.
  case openSession(String)
  case tellSession(String, String)
  case stopSession(String)
  /// More than one goes by that name. What they wanted said waits until they pick.
  case whichSession(String, [String], task: String?)
  /// A bug or an idea to log, with everything they said when there's more than "I found a bug".
  /// Not `sure` when it could also be about the work that's going on.
  case feedback(FeedbackKind, String?, sure: Bool)
  /// A Claude Project or one of its threads.
  case project(ProjectCommand)
}

/// The views of one job, and what they can do from there.
public enum ProgressView: Sendable, Equatable { case desktop, steps, full, short, ideas, doIt, keepWaiting }

/// What someone says to a long message they're dictating, or to the list of what it came down to.
public enum DraftCommand: Sendable, Equatable { case send, startOver, more, cancel }

/// A Claude Code session, by the words someone would call it.
public struct SpokenSession: Sendable, Equatable {
  public let id: String
  let words: Set<String>
  let project: Set<String>
  /// Open now, not one from last week.
  let open: Bool
  /// Open, and not done with what it was told. A finished one can still hear more, but that's a new task.
  let working: Bool
  public init(id: String, title: String, project: String, open: Bool = true, finished: Bool = false) {
    self.id = id
    self.open = open
    working = open && !finished
    self.project = Self.words(project)
    words = Self.split(title).union(self.project)
  }

  /// A project's name the way people say it: "PhotoBook" is "photo book".
  static func words(_ project: String) -> Set<String> {
    split(project.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression))
  }

  private static func split(_ s: String) -> Set<String> {
    Set(VoiceRouter.plain(s.replacingOccurrences(of: "-", with: " ")).split(separator: " ").map(String.init))
  }
}

/// Where Assistant's work can go.
public enum Handoff: String, Sendable, Equatable, Codable, CaseIterable {
  case document, slides, agent
  /// One page made to be looked at: a flyer, a poster, a one-pager.
  case design
  /// A new Cowork session in the Claude app on the wearer's Mac.
  case cowork
}

/// What the app is showing, which changes what words mean.
public struct VoiceContext: Sendable {
  public var approvalUp = false
  public var options: [String]? = nil
  /// It was still being read when they said yes.
  public var approvalUnread = false
  /// A different request took its place while they were talking.
  public var approvalChanged = false
  /// A reminder is going off, the app is offering something, or an answer is up.
  public var reminderUp = false
  public var offerUp = false
  public var answerUp = false
  public var runUp = false
  /// The run on the display is finished, so a new question may have nothing to do with it.
  public var runDone = false
  /// Assistant is asking if it's still needed.
  public var checkingIn = false
  public var assistantOn = false
  /// A document or deck Claude is working on with the wearer.
  public var draftOpen = false
  public var codeReady = false
  public var onCode = false
  public var onAgents = false
  public var lookOn = false
  /// Claude has a voice, and it's on.
  public var talks = false
  public var agents: [String] = []
  public var targets: [String] = []
  /// Every Claude Code session on the board.
  public var sessions: [SpokenSession] = []
  /// The folders Claude Code can work in on their computer.
  public var projects: [String] = []
  /// A job of Claude Code is up, with something it suggests to do next.
  public var ideaUp = false
  /// A task's plan or one of its questions is up.
  public var planUp = false
  /// They were asked if a bug is in this app, and it isn't.
  public var notFeedback = false
  /// What's up is waiting for a yes, a no or an answer.
  public var needsAnswer: Bool { approvalUp || approvalChanged || options != nil }
  /// The project of the session on the display.
  public var runProject: String?
  /// The Claude Projects they have, and which one is up, or which of its threads.
  public var boards: [ProjectBoard] = []
  public var projectUp: ProjectSpot?
  /// Their computer has answered: it knows folders, and no Claude Projects are connected.
  public var onlyFolders = false
  /// It has suggested threads. `ideasAsked` when they're all that's up, so a yes can only mean them.
  public var ideasUp = false
  public var ideasAsked = false
  /// Its pull request can be merged.
  public var mergeUp = false
  /// They were just asked if they're sure about that.
  public var mergeAsked = false
  public init() {}
}

public enum VoiceRouter {
  /// The words after "Claude", or nil when they weren't talking to Claude.
  /// Speech recognition writes the name a few ways. With the names of their `projects` it's surer that one of those was meant.
  /// While they're still talking it isn't `isFinal`, and the next word can still change what it means.
  public static func addressed(_ text: String, projects: [String] = [], isFinal: Bool = true) -> String? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // "Cloud" is a real word, so it only counts after a greeting, before a pause, or with a request after it.
    let start = #"^(?:(?:(?:um|uh|so|oh|well|now|and|yes|yeah|no|alright|all right|please|excuse me)[,.]?\s+){1,3}(?=(?:(?:hey|hi|hello|ok|okay)[,.!]?\s+)?claud))?(?:(?:um|uh|so|oh|well|excuse me)[,.]?\s+)?"#
    let after = "[,.!?]|\\s+\(isFinal ? request : requestSoFar)\(isFinal ? "|$" : "")"
    let name = "(?:(?:hey|hi|hello)[,.!]?\\s+(?:claude|claud|cloud|clod|clawed)|(?:hey|hi|hello)\\s+(?:cloth|clot|clawd)|(?:ok|okay|yo)[,.!]?\\s+(?:clod|clawed)|(?:(?:ok|okay|yo|hey|hi|hello)[,.!]?\\s+)?(?:claude|claud|(?:\(alikes))(?=\(after))))"
    let pattern = start + name + #"(?=$|[\s,.!?:])[\s,.!?:]*"#
    guard let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) ?? beforeProject(t, projects) else { return nil }
    let rest = String(t[r.upperBound...])
    // "Claude, has the market closed?" is to Claude: they paused, or asked.
    if t[r].contains(where: { ",.!?:".contains($0) }) && t[r].last?.isLetter != true && t[r].trimmingCharacters(in: .whitespaces).last?.isLetter != true || t.hasSuffix("?") {
      return rest.range(of: #"^(said|says|told|thinks|and i)\b"#, options: [.regularExpression, .caseInsensitive]) == nil ? rest : nil
    }
    // About Claude (or someone called Claude), not to Claude.
    let about = #"^(and (i|he|she|we|they|chat ?gpt|gemini|copilot)|or (chat ?gpt|gemini|copilot)|said|says|told|thinks|wants|was|has|had|monet|is (a|an|coming|going|done|not|in|on|at|really|great|good|pretty|so|just|probably|also|what|better|cheaper|faster|slower)|(can|could|will|would|might|may) (be|do|write|handle|make|also|probably|just)|did (that|this|it) (for|on|in|by)|does (it|that) (automatically|for)|wrote|helped|gave|made|might|costs?|seems?|works|already|just|code is)\b"#
    return rest.range(of: about, options: [.regularExpression, .caseInsensitive]) == nil ? rest : nil
  }

  /// The name on its own, as the recognizer may write it. Only for a whole utterance: "cloud" also starts real sentences.
  public static func soundsLikeName(_ text: String) -> Bool {
    plain(text).range(of: #"^((hey|hi|hello|ok|okay|yo|a|uh|um|so) )?(claud(e|es|ia|s)?|cloud(s|ed|y)?|clawed|clawd|claw(s)?|clod|clot|cloth|cla?us|clause|clyde|klaud(e|s)?|klaus|laud|quad)( (claude|cloud))?$"#, options: .regularExpression) != nil
  }

  private static func progressView(_ t: String, _ ctx: VoiceContext) -> ProgressView? {
    let said = t.replacingOccurrences(of: #"^(show me|show|open|go to|back to|give me|read me|read|let me see|see) (the |its |your )?|^the "#, with: "", options: .regularExpression)
    if ["full answer", "whole answer", "rest", "rest of it", "whole thing", "all of it", "everything", "more"].contains(said) { return .full }
    if ["short version", "short answer", "summary"].contains(said) { return .short }
    guard ctx.runUp else { return nil }
    if ["desktop view", "desktop", "computer view", "what's on my mac", "terminal view", "details", "what it looks like on my mac"].contains(said) { return .desktop }
    if ["steps", "progress", "how it's going", "where it is"].contains(said) { return .steps }
    if ["keep waiting", "just wait", "give it time", "it's fine"].contains(t) { return .keepWaiting }
    if ["what next", "what's next", "what now", "other ideas", "ideas", "suggestions", "what do you suggest", "what should i say", "what should i do next"].contains(said) { return ctx.runDone ? .ideas : nil }
    if ctx.ideaUp, ["do it", "do that", "yes do it", "yes do that", "yes", "yes please", "go ahead", "sounds good do it", "ok do it", "okay do it"].contains(t) { return .doIt }
    return nil
  }

  /// "Read it to me". Without "out loud" or "to me", only when there's something up that it can be about.
  private static func readAloud(_ t: String, _ ctx: VoiceContext) -> Bool {
    let what = #"(it|that|(all of |the rest of )?(it|that)|(the |your )?(full |whole |last |rest of the )?(answer|thing|rest|reply))"#
    if t.range(of: "^(read|say) (me )?\(what)( all)?( out| back)?( loud| aloud| to me)$|^read (aloud|out loud|to me)$", options: .regularExpression) != nil { return true }
    return (ctx.answerUp || ctx.runDone) && t.range(of: "^read (me )?\(what)( all)?( out)?$", options: .regularExpression) != nil
  }

  private static func voiceSwitch(_ t: String) -> Bool? {
    if t.range(of: #"^((turn|switch) )?(your |the )?voice on$|^(turn|switch) on (your |the )?voice$|^(talk|speak) to me$|^(start )?(read|reading|say|saying|speak|speaking) (your |the )?answers( out loud| aloud| to me)?$"#, options: .regularExpression) != nil { return true }
    if t.range(of: #"^((turn|switch) )?(your |the )?voice off$|^(turn|switch) off (your |the )?voice$|^mute your voice$|^(don't|do not|stop) (talk|talking|speak|speaking) (to me|out loud)$|^(don't|do not|stop) (read|reading|say|saying|speak|speaking) (your |the )?answers( out loud| aloud| to me)?$"#, options: .regularExpression) != nil { return false }
    return nil
  }

  /// "…and then run the tests. Send it": the message, and what to do with it. Nil while it's only the message.
  public static func draft(_ said: String) -> (message: String, does: DraftCommand)? {
    let whole = plain(said).replacingOccurrences(of: #"^(ok|okay|alright|all right|yes|yeah|yep|so|um|uh|no|actually|please|hey|claude)( claude)? "#, with: "", options: .regularExpression)
    let send = "(send it|send that|send this|send|send it now|send it off|send it please|that's it send it|that's all send it|go ahead and send it|you can send it|please send it)"
    if whole.range(of: "^\(send)$", options: .regularExpression) != nil { return ("", .send) }
    if whole.range(of: #"^(start over|start again|start from the beginning|scratch that|scratch all that|delete that|let me start over|let me start again)$"#, options: .regularExpression) != nil { return ("", .startOver) }
    if whole.range(of: #"^(add more|add something|add to it|there's more|one more thing|wait there's more|let me add something)$"#, options: .regularExpression) != nil { return ("", .more) }
    if whole.range(of: #"^(cancel|cancel it|cancel that|never mind|nevermind|forget it|don't send it|do not send it|don't send that|stop)$"#, options: .regularExpression) != nil { return ("", .cancel) }
    // At the end of a sentence it's for us, unless it belongs to it: "…and then send it".
    let end = #"[\s,;:]+(?:ok(?:ay)?[,.]?\s+|alright[,.]?\s+|that's (?:it|all)[,.]?\s+|claude[,.]?\s+|now[,.]?\s+)*send (?:it|that|this)(?: now| off| please)?[.!?]*$"#
    guard let r = said.range(of: end, options: [.regularExpression, .caseInsensitive]) else { return nil }
    let message = String(said[..<r.lowerBound]), before = message.split(separator: " ").last.map { $0.lowercased() } ?? ""
    let joins = ["and", "then", "to", "or", "but", "can", "could", "you", "i", "i'll", "we", "we'll", "they", "it", "he", "she", "don't", "not", "never", "should", "must", "will", "would", "who", "please", "just", "also", "automatically", "before", "after", "when", "that", "which"]
    if joins.contains(before) { return nil }
    return (message.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")), .send)
  }

  /// They've started something and are thinking about the rest, so give them longer.
  public static func unfinished(_ said: String) -> Bool {
    plain(said).range(of: #"(^| )(to|that|for|at|in|on|by|the|a|an|and|or|my|of|with|about|remind me|remember|set a timer|um|uh)$"#, options: .regularExpression) != nil
      || said.lowercased().range(of: #"\b(um|uh)[.,]*$"#, options: .regularExpression) != nil
  }

  /// The glasses have called it over, and it's only the beginning. What holds no words of theirs is never missing any: "hold on",
  /// "what are my agents working on", "Plan A" out of the choices they were given.
  public static func stopsShort(_ said: String, _ ctx: VoiceContext = VoiceContext()) -> Bool {
    guard Turn.stopsShort(said) else { return false }
    switch route(said, ctx) {
    case .ask, .remind, .remember, .todo, .forget, .finished, .look, .agent, .code, .followUp, .assistant, .make, .tellSession, .feedback, .project: return true
    case .answer(let one): return ctx.options?.contains(one) != true
    default: return false
    }
  }

  /// Said after the beginning of something else, it's meant by itself: "never mind", "be quiet", a yes or no to what's up. Anything else may be
  /// the rest: "how do I get", "home".
  static func dropsIt(_ said: String, _ ctx: VoiceContext) -> Bool {
    switch route(said, ctx) {
    case .stop, .quiet, .approve, .confirmByTap, .readFirst: true
    case .home: plain(said) == "close"
    default: false
    }
  }

  public static func route(_ said: String, _ ctx: VoiceContext = VoiceContext(), now: Date = Date()) -> VoiceCommand {
    let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
    let t = normalize(text)

    // Before anything else, because it's for any screen. It never allows or denies what's up: that waits.
    if ctx.options?.contains(where: { normalize($0) == t }) != true, let f = feedback(text, ctx) { return .feedback(f.kind, f.said, sure: f.sure) }

    // Approvals match whole phrases only: "allow me to explain" must never approve anything.
    if ctx.approvalUp || ctx.approvalChanged {
      // Judged on what was really said: "can we allow it?" is a question, though `t` has lost its "can we".
      let said = plain(text)
      let asking = text.hasSuffix("?") || said.range(of: #"^(can|could|would|should|do(?! not| it)|does|is|are|will|may|what|why|how|who|if)\b"#, options: .regularExpression) != nil
      if !asking {
        let yes = #"^(yes|yeah|yep)( please)?$|^(yes |yeah |yep |okay |ok |sure )?(please )?(allow|approve)( it| this| that)?( please)?$|^approved$|^(yes |yeah |okay |ok )?(do it|go ahead)( please)?$"#
        let no = #"^(no|nope|deny|reject|don't|dont|do not|not now|not yet|never|wait|hold on|hang on|nah|decline|refuse|block it|skip it|cancel it|absolutely not|not that one|i don't think so|(oh|well|actually|please) (no|don't))( |$)"#
        if said.range(of: yes, options: .regularExpression) != nil {
          if ctx.assistantOn || ctx.approvalChanged { return .confirmByTap }
          return ctx.approvalUnread ? .readFirst : .approve(true)
        }
        if said.range(of: no, options: .regularExpression) != nil { return ctx.approvalChanged ? .confirmByTap : .approve(false) }
        if ["ok", "okay", "sure", "fine", "that's fine", "sounds good", "alright"].contains(said) { return .confirmByTap }
      }
    }

    if ctx.reminderUp {
      if ["done", "got it", "ok", "okay", "stop", "dismiss", "thanks", "thank you", "i did it", "did it", "yes", "alright"].contains(t) { return .reminderDone }
      if t.range(of: #"^(snooze|later|not now|not yet|remind me (again|later)|(ten|10) more minutes|in (ten|10) minutes)( for)?( ten minutes| 10 minutes)?$"#, options: .regularExpression) != nil { return .reminderAgain }
    }
    if ctx.offerUp {
      if ["yes", "yeah", "yep", "sure", "ok", "okay", "remind me", "do it", "yes please", "please do", "take notes", "go ahead"].contains(t) { return .offer(true) }
      if ["no", "nope", "no thanks", "no thank you", "not now", "skip", "skip it", "don't"].contains(t) { return .offer(false) }
    }
    if ctx.checkingIn, ["yes", "yeah", "yep", "keep going", "yes keep going", "still going", "carry on", "keep listening", "i'm still here", "still here", "yes i am", "yes please", "sure", "continue", "go on"].contains(t) { return .keepGoing }
    if ctx.checkingIn, ["no", "nope", "no thanks", "no thank you", "no we're done", "no i'm done"].contains(t) { return .wrapUp(nil) }
    if let options = ctx.options, let exact = options.first(where: { normalize($0) == t }) { return ctx.assistantOn ? .confirmByTap : .answer(exact) }
    if ctx.codeReady, !ctx.assistantOn, ["new task", "a new task", "new code task", "new coding task", "start a new task", "i have a new task", "give claude code a task", "i have a long one", "this is a long one",
        "this will be long", "this will take a while", "take your time", "let me explain", "let me explain it"].contains(t) { return .dictate }
    if let on = voiceSwitch(t) { return .voice(on) }
    let aloud = !ctx.assistantOn && !ctx.needsAnswer && readAloud(t, ctx)
    if aloud, ctx.talks { return .readAloud }
    if ctx.runUp && !ctx.needsAnswer || ctx.answerUp, let v = progressView(t, ctx) { return .view(v) }
    if aloud { return .readAloud }
    if ["help", "what can i say", "what can i ask", "what can you do", "what can i ask you", "what do i say", "how does this work"].contains(t), !(ctx.assistantOn && t == "what do i say") { return .help }
    if ["show that again", "show me that again", "say that again", "repeat that", "what did you say", "what was that", "last answer", "show the last answer",
        "show me the last answer", "what was the answer", "bring that back"].contains(t) { return .showLast }
    if let m = t.range(of: #"^(bigger|larger|smaller) text$|^(make )?(the )?text (bigger|larger|smaller)$"#, options: .regularExpression) {
      return .textSize(bigger: !t[m].contains("smaller"))
    }

    if ["stop", "stop it", "cancel", "never mind", "nevermind", "forget it", "forget about it", "never mind that", "stop talking", "stop that", "stop working", "stop doing that", "no stop", "never mind stop", "cancel that", "hold on", "pause", "that's enough"].contains(t) {
      return t == "pause" && (!ctx.runUp || ctx.runDone) ? .quiet : .stop
    }
    if !ctx.assistantOn, asksForFolders(t, ctx) { return .ask(text) }
    if !ctx.assistantOn, let c = aboutProjects(t, text, ctx) { return .project(c) }
    // "Ask Claude Code to…" comes off first, so what's left can name a session or a project.
    let forCode = ctx.codeReady ? askedOfCode(text) : nil
    if ctx.codeReady, !ctx.assistantOn, let c = aboutSession(forCode.map(normalize) ?? t, forCode ?? text, ctx) { return c }
    // "Stop stop stop", "wait, stop", "stop everything": never a message to the job they want stopped.
    if t.range(of: #"^((no|wait|whoa|ah|oh|hang on|hold on|i said|you know what) )*(stop|cancel|abort|never mind|nevermind)( (stop|it|that|this|now|right now|everything|running|working|claude|what you're doing|the (agent|task|job|whole thing)))*$"#, options: .regularExpression) != nil
        || ctx.options == nil && t.range(of: #"^hang on$|^wait( wait)*$"#, options: .regularExpression) != nil { return .stop }
    // Keeping it to themselves. In a meeting this pauses the notes instead of ending them.
    if ["be quiet", "go quiet", "quiet", "hide", "hide everything", "clear the screen", "mute", "pause listening", "stop recording", "stop recording this", "don't record this",
        "go off the record", "off the record", "this is off the record", "privacy", "privacy please", "some privacy please"].contains(t)
        || !ctx.assistantOn && ["stop listening", "don't listen"].contains(t) { return .quiet }
    if ["thanks", "thank you", "thanks a lot", "thank you very much", "that's all", "that's it", "got it", "ok", "okay", "great", "perfect", "cool", "nice", "never mind thanks", "all good", "i'm good", "good job"].contains(t),
       ctx.options == nil { return .home }
    if ["save that", "save this", "save it", "save this answer", "save that answer", "save the answer", "keep that", "keep this", "send that to my phone", "put that in my notes", "add that to my notes"].contains(t)
        || ctx.answerUp && ["remember that", "remember this"].contains(t) && !(ctx.lookOn && t == "remember this") { return .saveAnswer }
    if ["start over", "new conversation", "new chat", "start a new conversation", "start a new chat", "new topic", "clear the chat"].contains(t) { return .newChat }
    if !ctx.assistantOn, ["what did i miss", "what'd i miss", "did i miss anything", "what have i missed", "anything new", "catch me up",
        "notifications", "my notifications", "show notifications", "show my notifications", "show me my notifications", "open notifications", "open my notifications", "check my notifications", "any notifications"].contains(t) { return .missed }
    if ["i'm home", "i'm back home", "i'm home again", "i'm back"].contains(t), !ctx.runUp { return .away(nil) }
    if let place = visiting(text) { return .away(place) }
    if ["home", "go home", "go back home", "close"].contains(t) { return .home }
    if ["next", "more", "next page", "keep going"].contains(t) { return .next }
    if ["back", "previous", "go back", "previous page"].contains(t) { return .back }
    if ["agents", "show agents", "show my agents", "my agents", "check on my agents", "how are my agents", "how are my agents doing", "what are my agents doing", "what are the agents doing", "what are my agents working on",
        "jobs", "my jobs", "show jobs", "show my jobs", "show me my jobs", "check my jobs", "how are my jobs", "how are my jobs doing", "how's my job", "how's my job doing", "how's my job going", "is my job done", "are my jobs done",
        "agent status", "job status", "what's my job doing", "what's the status of my job", "what's the status of my jobs", "what's the status of my agents"].contains(t) { return .showAgents }
    if ctx.codeReady, ["code", "code mode", "show code", "open code"].contains(t) { return .showCode }

    // Reminders and timers
    if t.range(of: #"^(cancel|stop|turn off|clear) (the |my |that |this )?(\S+ ){0,3}(timer|reminder|alarm)$"#, options: .regularExpression) != nil { return .cancelReminder }
    if let r = Reminder.parse(text, now: now) { return .remind(r) }

    if let options = ctx.options { return isNewQuestion(t) ? .ask(text) : ctx.assistantOn ? .confirmByTap : .answer(match(text, options)) }

    let asks = text.contains("?") || t.range(of: #" (what|who|when|where|which|how) (was|is|did|directed|should|do|can)\b| can you | tell me "#, options: .regularExpression) != nil
      || text.range(of: #"[,.] (what|who|where|when|how|any|should|can|is|are)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    // Assistant
    if ctx.assistantOn {
      if let r = after(t, ["wrap up", "wrap it up", "wrap this up", "we're done", "we're done here", "that's a wrap", "stop listening", "stop taking notes", "end assistant", "end the meeting", "end meeting", "the meeting's over", "meeting's over"]),
         r.isEmpty || r.range(of: #"^(and|then|as|into|now|here|for me)\b"#, options: .regularExpression) != nil {
        return .wrapUp(handoff(in: r))
      }
      if t.hasPrefix("send this to") || t.hasPrefix("send it to") || t.hasPrefix("put this in") || t.hasPrefix("put it in") || t.hasPrefix("turn this into") {
        if let h = handoff(in: t) { return .wrapUp(h) }
      }
      if ["capture this", "capture that", "take a picture", "take a photo", "get this", "get that", "add this to the notes", "remember this slide", "save this whiteboard"].contains(t) {
        return .capture
      }
      if ["what should i say", "what do i say", "help me out", "what should i ask", "any ideas"].contains(t) { return .nudge }
    }
    if let r = after(t, ["start assistant", "assistant mode", "assistant", "take notes", "start taking notes", "listen in", "listen to this meeting",
                         "record this meeting", "help me with this meeting", "sit in on this", "work with me", "let's think", "let's work", "i'm working"]) {
      // "I'm working late" and "assistant coach" aren't asking it to listen in.
      if let about = Optional(r), !(asks && ["i'm working", "let's work", "let's think", "work with me"].contains { t.hasPrefix($0) }), about.isEmpty || !["assistant", "i'm working", "let's work", "let's think", "work with me"].contains(where: { t.hasPrefix($0 + " ") })
          || about.range(of: "^(on|through|about|with|mode)\\b", options: .regularExpression) != nil {
      let about = strip(r, ["on ", "through ", "about ", "in ", "for "])
      return .assistant(about: about.isEmpty ? nil : original(about, in: text))
      }
    }

    // "Remember this wine", "remember where I parked": one photo, kept as a sentence.
    if !ctx.assistantOn, let r = after(t, ["remember"]), r.range(of: #"^(this(?! (is|was|will|one time))|where i('m)? ?parked|where i left (this|it|the car)|my (parking )?spot)( \w+){0,3}$"#, options: .regularExpression) != nil {
      return ctx.lookOn ? .rememberSeen(strip(r, ["this "]) == "this" ? "" : original(strip(r, ["this "]), in: text)) : .lookIsOff
    }

    // Memory and the to-do list
    if let r = after(t, ["remember to"]), !r.isEmpty {
      if let timed = Reminder.parse("remind me to " + original(r, in: text), now: now), timed.at != nil { return .remind(timed) }
      return .todo(original(r, in: text))
    }
    if let r = after(t, ["remember that", "remember", "make a note that", "note that", "keep in mind that", "keep in mind"]), !r.isEmpty, !asks, !["me", "what", "down"].contains(r), !r.hasPrefix("when ") {
      return .remember(original(r, in: text).trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
    }
    if let r = after(t, ["don't let me forget to", "don't let me forget", "don't forget to", "add to my list", "add to my to do list", "put on my list"]), !r.isEmpty {
      let what = original(strip(r, ["to "]), in: text)
      if let timed = Reminder.parse("remind me to " + what, now: now), timed.at != nil { return .remind(timed) }
      return .todo(what)
    }
    let list = #" (to|on|onto) (my|the) (list|to[- ]?do list|to[- ]?dos?)$"#
    if let verb = after(t, ["add", "put"]), let end = verb.range(of: list, options: .regularExpression), end.lowerBound > verb.startIndex {
      return .todo(theirWords(String(verb[..<end.lowerBound]), in: text))
    }
    if ["undo that", "put that back", "undo"].contains(t) { return .undo }
    if ["forget that", "don't remember that", "forget the last thing", "forget the last thing i said", "forget what i said"].contains(t) { return .forget("") }
    if let r = after(t, ["forget about", "forget that", "forget"]), !r.isEmpty, !asks { return .forget(original(r, in: text)) }
    if let m = t.range(of: #"^(cross|check|take|tick) (.+) off( my list| the list)?$"#, options: .regularExpression) {
      let r = t[m].replacingOccurrences(of: #"^\w+ | off( my list| the list)?$"#, with: "", options: .regularExpression)
      return .finished(theirWords(r, in: text))
    }
    if !asks, let m = t.range(of: #"^(mark|check off|cross off|i finished|i've finished|i'm done with|done with) (off )?(.+?)( as done| done| off| off my list)?$"#, options: .regularExpression) {
      let r = t[m].replacingOccurrences(of: #"^(mark|check off|cross off|i finished|i've finished|i'm done with|done with) (off )?"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"( as done| done| off| off my list)$"#, with: "", options: .regularExpression)
      if !t.hasPrefix("mark") || t.hasSuffix("done") { return .finished(theirWords(r, in: text)) }
    }
    if ["brief me", "give me a briefing", "morning briefing", "catch me up on my day", "brief me on my day", "what's my day look like", "how's my day looking"].contains(t) { return .brief }

    // Destinations
    if let r = after(t, ["switch to", "switch over to", "use my", "use the", "route to", "send code to"]), !ctx.targets.isEmpty,
       let hit = named(r, ctx.targets) { return .switchTo(hit) }

    if t.range(of: #"^(switch|change|go|use|turn on)( over| back)?( to)?( the| my)? (local|remote|defaults?)( mode)?$"#, options: .regularExpression) != nil {
      return .switchPlace(t.contains("remote") ? .remote : t.contains("local") ? .local : nil)
    }

    // Agents by name: "ask Research to compare…", "tell Bookkeeper…"
    for name in ctx.agents.sorted(by: { $0.count > $1.count }) {
      let n = normalize(name)
      for verb in ["ask", "tell", "have", "get", "send this to", "hand this to"] {
        for form in ["\(verb) \(n) ", "\(verb) the \(n) ", "\(verb) my \(n) "] where t.hasPrefix(form) {
          let task = strip(String(t.dropFirst(form.count)), ["agent ", "to ", "about "])
          if !task.isEmpty { return .agent(task: original(task, in: text), name: name) }
        }
      }
    }
    if let r = after(t, ["start an agent to", "start an agent", "have an agent", "get an agent to", "ask an agent to", "send an agent to", "kick off an agent to", "agent"]) {
      let task = strip(r, ["to ", "that ", "and "])
      if task.isEmpty { return .showAgents }
      // An agent works in the cloud and can't see their folders.
      if ctx.codeReady, needsComputer(task, projects: ctx.projects) { return .code(original(task, in: text), cloud: false) }
      return .agent(task: original(task, in: text), name: nil)
    }

    // Documents and decks. While a draft is open, talk about it goes to the draft.
    if let h = making(t) { return .make(h, text) }
    if ctx.draftOpen, t.range(of: #"\b(slides?|deck|presentation|doc|document|draft|page|section|heading|title)\b"#, options: .regularExpression) != nil {
      return .followUp(text)
    }

    // Look. "What's this week's weather" isn't about what's in front of them.
    let bare = ["look", "look at this", "look at that", "take a look", "see this"].contains(t)
    let time = "(week|weekend|month|year|morning|afternoon|evening|season|quarter|time)"
    // Asked about the answer they're reading, "that" is the answer, and "this" needs a thing after it.
    let talk = "(\\w+ )?(deal|objection|meeting|call|question|problem|issue|situation|project|good time|supposed|going to|in (dollars|euros|celsius|miles))\\b"
    let that = ctx.answerUp ? "(this|these)(?= \\w)" : "(this|that|these|those)", this = ctx.answerUp ? "(this|these)(?= \\w)" : "(this|these)"
    if ctx.lookOn {
      if bare { return .look(nil) }
      if t.range(of: "^(how do i|can i|should i|how does|how should i)( \\w+){0,4} \(this)\\b(?! (\(time)|\(talk)|again|way|one time))|^how (big|heavy|far|tall) (is|are) (this|that)\\b|^translate (this|that) \\w+", options: .regularExpression) != nil { return .look(text) }
      if t.range(of: "^(what|who|which|where)('s| is| are| was)? (\(that)|i looking|am i looking)\\b(?! (\(time)|\(talk)|(thing |stuff )?(i hear|called)|\\w+ (\\w+ mentioned|from|with|who|that)))|^what (does|do) (this|these)( \\w+){0,2} (say|mean|do)\\b|^(what kind of|what type of|how much|how old|is|are)( \\w+){0,3} (this|these)\\b(?! (\(time)|\(talk)|true|right|correct|idea|a good idea|because))", options: .regularExpression) != nil
          || t.hasPrefix("read this") || t.hasPrefix("translate this") {
        return .look(text)
      }
    } else if bare || !ctx.runUp && !ctx.assistantOn && t.range(of: "^((what|who)('s| is| are) (this|these)\\b(?! (\(time)|(thing )?(i hear|called)))|what am i looking at|(read|translate) this\\b)", options: .regularExpression) != nil {
      return .lookIsOff
    }

    // Code. "in the cloud" counts only at the start or end, so "fix the cloud upload" stays local.
    var spoken = text
    var cloud = false
    for p in [#"^in the cloud[,:]?\s+"#, #"[\s,]+(?:in|on) the cloud[.!]?$"#] {
      if let r = spoken.range(of: p, options: [.regularExpression, .caseInsensitive]) { spoken.removeSubrange(r); cloud = true }
    }
    if ctx.codeReady {
      let c = normalize(spoken)
      if let r = askedOfCode(spoken) { return .code(r, cloud: cloud) }
      if let r = after(c, ["code", "in code", "claude code", "in the terminal", "in my terminal"]), !r.isEmpty {
        return .code(original(strip(r, ["to "]), in: spoken), cloud: cloud)
      }
      if cloud || ctx.onCode && !ctx.runUp { return .code(spoken, cloud: cloud) }
      let free = !ctx.runUp && ctx.projectUp == nil
      if free, needsComputer(spoken, projects: ctx.projects) { return .code(spoken, cloud: false) }
      // Another project than the one on the display.
      if ctx.runUp, !ctx.approvalUp, !ctx.approvalChanged, let named = project(in: spoken, ctx.projects) ?? mayName(spoken, ctx.projects), VoiceRouter.spoken(named) != ctx.runProject.map(VoiceRouter.spoken) {
        return .code(spoken, cloud: false)
      }
      // "In the shop project, fix the checkout bug", with no session there yet.
      let task = c.firstMatch(of: /^(?:in|for|on) (?:the|my) .+? project,? (?:(?:can|could|would|will) you )?(?:please )?(.+)$/).map { String($0.1) }
      if free, looksLikeCode(task ?? c) { return .code(spoken, cloud: false) }
    }

    // A message can't reach a job that's waiting for a yes or no, and sending one would take the card away.
    if ctx.approvalUp || ctx.approvalChanged { return .ask(text) }
    if ctx.runUp { return ctx.runDone && isNewQuestion(t) ? .ask(text) : .followUp(text) }
    if let here = ctx.projectUp { return isNewQuestion(t) ? .ask(text) : .project(.tell(here, text)) }
    if ctx.onAgents { return .agent(task: text, name: nil) }
    return .ask(text)
  }

  /// A question that stands on its own ("what's the weather"), not one about the work on the display ("why did you change that").
  static func isNewQuestion(_ t: String) -> Bool {
    t.range(of: #"^(what|who|when|where|how|which|whose|is|are|will|does|do|did|should|tell me|explain|define|convert)('s|'re)?\b"#, options: .regularExpression) != nil
      && t.range(of: #"\b(it|its|that|this|them|those|these|they|you|your|again|instead|else|the (report|pr|pull request|branch|files?|changes?|code|results?|list|table|draft|summary|tests?|agent|deck|slides?|document))\b"#,
                 options: .regularExpression) == nil
  }

  /// "I'm in Rome this week". Only when speech recognition heard a name, so "I'm in a meeting" is nothing.
  static func visiting(_ said: String) -> String? {
    let s = said.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
    guard let m = s.wholeMatch(of: /I'm (?:in|visiting|staying in|traveling in) ((?:[A-Z][\p{L}'.-]+)(?:,? [A-Z][\p{L}'.-]+){0,3})(?: (?:this|until|till|for|right now|now|today|tonight|through|with)\b[^,.?]*)?/) else { return nil }
    let not: Set<String> = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
                            "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "Zoom", "Teams", "Code", "Claude", "Assistant", "Slack", "I", "Sales", "HubSpot", "Outlook", "Excel", "PowerPoint", "Word", "Google", "HubSpot"]
    let place = String(m.1)
    return not.contains(place.split(separator: " ").first.map(String.init) ?? place) ? nil : place
  }

  // MARK: Many sessions at once

  private static func aboutSession(_ t: String, _ text: String, _ ctx: VoiceContext) -> VoiceCommand? {
    if ["what needs me", "who needs me", "what needs my attention", "does anything need me", "does anyone need me", "what's waiting on me", "what's waiting for me", "who's waiting on me", "who's waiting for me",
        "next one", "next session", "the next one", "next up"].contains(t) { return .nextSession }
    if ["sessions", "my sessions", "show sessions", "show my sessions", "show me my sessions", "all sessions", "show all my sessions", "how are my sessions", "how are my sessions doing", "status", "what's running", "how's everything going",
        "how is everything going", "session status", "what's everyone working on", "what is everyone working on"].contains(t) { return .showCode }
    guard !ctx.sessions.isEmpty else { return nil }
    func pick(_ name: String, task: String? = nil, _ found: (String) -> VoiceCommand) -> VoiceCommand? {
      let hits = sessions(called: name, in: ctx.sessions)
      return hits.count == 1 ? found(hits[0]) : hits.isEmpty ? nil : .whichSession(name, hits, task: task)
    }
    func tell(_ name: String, _ task: String) -> VoiceCommand? {
      let hits = told(name, in: ctx.sessions)
      if let hit = hits.first { return hits.count == 1 ? .tellSession(hit, task) : .whichSession(name, hits, task: task) }
      // Only the project was named, and everything there has finished: a new task. Unless that's what is on the display.
      let named = sessions(called: name, in: ctx.sessions), here = ctx.runProject.map(SpokenSession.words)
      if named.isEmpty || ctx.runUp && ctx.sessions.contains(where: { named.contains($0.id) && $0.project == here }) { return nil }
      return .code(text, cloud: false)
    }
    if let (name, task) = forSession(text, ctx.sessions), let c = tell(name, task) { return c }
    // One of their projects, with nothing open in it: start there.
    if !ctx.runUp, let m = plain(text.replacingOccurrences(of: "-", with: " ")).wholeMatch(of: /(?:in|for|on) (?:the|my) (.+?) project (?:(?:can|could|would|will) you )?(?:please )?(.+)/) {
      let hits = sessions(called: String(m.1), in: ctx.sessions)
      if !hits.isEmpty, !ctx.sessions.contains(where: { $0.working && hits.contains($0.id) }) || looksLikeCode(String(m.2)) { return .code(text, cloud: false) }
    }
    if let m = t.firstMatch(of: /^(?:in|for|on) (?:the |my )?(.+)$/) {
      let words = plain(String(m.1).replacingOccurrences(of: "-", with: " ")).split(separator: " ").map(String.init)
      let known = ctx.sessions.contains { s in !s.working && s.project.count > 1 && s.project.isSubset(of: words.prefix(s.project.count)) }
      if known, !ctx.sessions.contains(where: { $0.working && !$0.project.isEmpty && $0.project.isSubset(of: words.prefix($0.project.count)) }), !ctx.runUp { return .code(text, cloud: false) }
    }
    if let name = after(t, ["stop"]), t.range(of: #" (timer|reminder|alarm)$"#, options: .regularExpression) == nil, let c = pick(name, { .stopSession($0) }) { return c }
    if let m = t.wholeMatch(of: /(?:how's|how is|what's|what is) (.+?) (?:doing|going|coming along|up to|at)/), let c = pick(String(m.1), { .openSession($0) }) { return c }
    // "Show me the dark mode one". Without "one" or "session" it could be about anything.
    if let r = after(t, ["show me", "show", "open", "go to", "pull up", "check on"]), r.hasSuffix(" one") || r.hasSuffix(" session") || r.hasSuffix(" terminal"),
       let c = pick(r, { .openSession($0) }) { return c }
    // An agent by that name comes first.
    guard let r = after(t, ["tell", "ask", "have", "get"]), !ctx.agents.contains(where: { (r + " ").hasPrefix(normalize($0) + " ") || r.hasPrefix("the \(normalize($0)) ") || r.hasPrefix("my \(normalize($0)) ") }) else { return nil }
    let words = r.split(separator: " ").map(String.init)
    // The name ends at "one", or at the first word that joins it to the request. A word of the request
    // must never help choose between two sessions, or it goes to the wrong one.
    let joins: Set<String> = ["to", "about", "that", "why", "how", "what", "when", "where", "who", "if", "whether", "for", "not"]
    let ends: Set<String> = ["one", "session", "terminal"]
    let stop = words.firstIndex { joins.contains($0) } ?? words.count, end = words[..<stop].firstIndex(where: ends.contains).map { $0 + 1 }
    let lengths = end.map { [$0] } ?? (stop < words.count ? [stop] : Array((1..<max(words.count, 2)).reversed()))
    for n in lengths where n > 0 && n < words.count {
      let name = words[..<n].joined(separator: " "), task = strip(words[n...].joined(separator: " "), ["to ", "that "])
      let said = original(task, in: text)
      // A question about what was done is for the one that did it.
      if let c = onlyAsks(said) ? pick(name, task: said, { .tellSession($0, said) }) : tell(name, said) { return c }
    }
    return nil
  }

  private static func askedOfCode(_ text: String) -> String? {
    guard let r = text.range(of: #"^((can|could|would) you )?(please )?(ask|tell|have|get|let) (claude|claud|\#(alikes)) code (to )?(?=\w)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
    return String(text[r.upperBound...])
  }

  /// "For the shop-api integration, can you add webhooks", "can you add tests in the checkout session".
  private static func forSession(_ text: String, _ all: [SpokenSession]) -> (name: String, task: String)? {
    let said = text.replacingOccurrences(of: "’", with: "'")
    guard said.range(of: #"\b(new|fresh|separate|another) (session|terminal|one)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
    // Where the name ends: at "can you", at a comma, or after "one" or "session".
    let first = [#"^(?:for|in|on|with) (.+?),? (?:can you|could you|would you|will you|please|i want you to|i need you to|i'd like you to|go ahead and)(?: please)? (.+)$"#,
                 #"^(?:for|in|on|with) ([^,:]+)[,:] (.+)$"#, #"^(?:for|in|on|with) ((?:the|my) .+? (?:one|session|terminal|project)) (.+)$"#]
    let last = #"^(?:(?:can|could|would|will) you |please )?(.+) (?:for|in|on) ((?:the|my) [^,]+?)[.?!]*$"#
    func parts(_ p: String) -> (String, String)? {
      guard let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive), let m = r.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
            let a = Range(m.range(at: 1), in: said), let b = Range(m.range(at: 2), in: said) else { return nil }
      return (String(said[a]), String(said[b]))
    }
    for p in first { if let (name, task) = parts(p), means(name, all, leading: true) { return (name, task) } }
    if let (task, name) = parts(last), means(name, all, leading: false) {
      // "Tell me what's in the shop project" is about the project, so it isn't cut short.
      let whole = plain(task).range(of: #"(^| )(what's|what|who's|who|where's|is|are|was|were|be|there|anything|everything|something|files|folders|left|new|next|happening|changed|wrong)$"#, options: .regularExpression) != nil
      return (name, whole ? text : task)
    }
    return nil
  }

  /// Whether a name is plainly a session's. "For the trip, what should I pack" isn't about the trip planner's code.
  private static func means(_ name: String, _ all: [SpokenSession], leading: Bool) -> Bool {
    let hits = sessions(called: name, in: all), words = nameWords(name)
    if hits.isEmpty { return false }
    if plain(name).range(of: #" (one|session|terminal)$"#, options: .regularExpression) != nil { return true }
    // Work on a project whose sessions are all closed gets a new one.
    guard all.contains(where: { hits.contains($0.id) && $0.open }) else { return false }
    if plain(name).hasSuffix(" project") { return true }
    let whole = all.contains { hits.contains($0.id) && !$0.project.isEmpty && $0.project.isSubset(of: words) }
    return words.count > 1 || leading && whole
  }

  /// The one they mean, out of the few they were shown.
  public static func choose(_ said: String, from few: [SpokenSession]) -> String? {
    let hits = sessions(called: said, in: few)
    return hits.count == 1 ? hits[0] : nil
  }

  private static func nameWords(_ name: String) -> [String] {
    let filler: Set<String> = ["the", "my", "one", "session", "terminal", "that", "claude", "code", "project"]
    return plain(name.replacingOccurrences(of: "-", with: " ")).split(separator: " ").map(String.init).filter { !filler.contains($0) }
  }

  /// The sessions a name could mean. Every word has to be in the title or the project.
  static func sessions(called name: String, in all: [SpokenSession]) -> [String] {
    let words = nameWords(name)
    // "Me", "him" and "it" aren't names.
    guard !words.isEmpty, words.contains(where: { $0.count > 2 }), !["him", "her", "them", "everyone", "about", "what", "how", "this", "these", "those"].contains(words[0]) else { return [] }
    func found(_ words: [String]) -> [SpokenSession] { words.isEmpty ? [] : all.filter { s in words.allSatisfy(s.words.contains) } }
    // "The shop-api integration": people add a word for what it is.
    let kinds: Set<String> = ["integration", "repo", "app", "work", "stuff", "task", "thing", "build", "agent"]
    var hits = found(words)
    if hits.isEmpty { hits = found(words.filter { !kinds.contains($0) }) }
    // One that's open comes before last week's.
    let open = hits.filter(\.open)
    return (open.isEmpty ? hits : open).map(\.id)
  }

  /// The sessions someone means to tell something. Naming a project means what's being worked on there. One that has finished
  /// has to be named itself, by a word from its title, or as "the shop-api one".
  private static func told(_ name: String, in all: [SpokenSession]) -> [String] {
    let hits = sessions(called: name, in: all), words = nameWords(name)
    if plain(name).range(of: #" (one|session|terminal)$"#, options: .regularExpression) != nil { return hits }
    return all.filter { s in hits.contains(s.id) && (s.working || words.contains { s.words.contains($0) && !s.project.contains($0) }) }.map(\.id)
  }

  // MARK: Pieces

  /// Lowercase words, without politeness or throat-clearing taken off, except "um".
  static func plain(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: #"[^a-z0-9' ]"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\b(um|uh|er|hmm)\b"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
  }

  /// Lowercase and without punctuation, but with every word that was said.
  static func bare(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"[.,!?;:“”"]"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces)
  }

  static func normalize(_ s: String) -> String {
    bare(s)
      .replacingOccurrences(of: #"^((um|uh|er|okay|ok|so|well|oh|hey|actually) )+"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"^(i want you to|i need you to) "#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"^(please|can you|could you|can we|would you)( please)? "#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #" please$"#, with: "", options: .regularExpression)
  }

  /// What follows the longest matching phrase, or nil. Matches whole words.
  private static func after(_ t: String, _ phrases: [String]) -> String? {
    for p in phrases.sorted(by: { $0.count > $1.count }) {
      if t == p { return "" }
      if t.hasPrefix(p + " ") { return String(t.dropFirst(p.count + 1)) }
    }
    return nil
  }

  private static func strip(_ s: String, _ prefixes: [String]) -> String {
    for p in prefixes where s.hasPrefix(p) { return String(s.dropFirst(p.count)) }
    return s
  }

  /// The wearer's own wording and capitalization for the tail of a request.
  private static func original(_ tail: String, in text: String) -> String {
    let want = tail.split(separator: " ").count
    let words = text.split(separator: " ")
    guard want > 0, want <= words.count else { return tail }
    return words.suffix(want).joined(separator: " ")
  }

  /// The same words as they were said, capitals and all.
  private static func theirWords(_ part: String, in text: String) -> String { text.range(of: part, options: .caseInsensitive).map { String(text[$0]) } ?? part }

  private static func handoff(in t: String) -> Handoff? {
    if t.range(of: cowork, options: .regularExpression) != nil { return .cowork }
    if t.range(of: #"\b(slides?|deck|presentation)\b"#, options: .regularExpression) != nil { return .slides }
    if t.range(of: #"\b\#(designs)\b"#, options: .regularExpression) != nil { return .design }
    if t.range(of: #"\b(docs?|document|write ?up)\b"#, options: .regularExpression) != nil { return .document }
    if t.range(of: #"\bagent\b"#, options: .regularExpression) != nil { return .agent }
    return nil
  }

  private static let designs = "(flyers?|posters?|one[- ]pagers?|infographic|invitation|brochure|handout)"

  /// However speech recognition spells it.
  private static let cowork = #"\bco[- ]?work\b"#

  static func making(_ t: String) -> Handoff? {
    // "Open this in Cowork", "make a slide deck in Cowork". A question about Cowork is just a question.
    if t.range(of: #"^(let's |lets |i want to |i need to |help me )?(open|start|make|turn|create|build|draft|write|do(?! (i|you|we|they)\b)|put|send|take|move|continue|finish|work on|spin up|use)\b.*"# + cowork,
               options: .regularExpression) != nil { return .cowork }
    // "Turn these ideas into a slide deck"
    if let r = t.range(of: #"^(let's |lets |i want to |i need to |help me )?(turn|make) .+ into (a |an |some )?([a-z]+ ){0,2}(deck|slides|presentation|doc|document|\#(designs))($| (for|about|with|on|and|that)\b)"#,
                       options: .regularExpression) {
      return handoff(in: String(t[r]).components(separatedBy: " into ").last ?? t)
    }
    guard t.range(of: #"^(let's |lets |i want to |i need to |help me )?(make|create|start|draft|write|build|put together|spin up|open)( me| us| up)? (a |an |the |my |this |that |some )?([a-z]+ ){0,3}(deck|slides|presentation|doc|document|google doc|claude doc|\#(designs))\b"#,
                  options: .regularExpression) != nil else { return nil }
    return handoff(in: t)
  }

  private static func looksLikeCode(_ t: String) -> Bool {
    let sure = "(bug|code|codebase|middleware|endpoint|api|repo|pull request|pr|component|database|migration|auth|lint)"
    // "Write an email to Sam about the API" is writing, not code.
    if t.range(of: #"^write (me )?(a |an |the )?([a-z]+ ){0,2}(email|e-mail|note|message|letter|text|follow[- ]?up|statement|press release|proposal|post)\b"#, options: .regularExpression) != nil { return false }
    let maybe = "(function|tests?|branch|commit|build|module|login|crash|script|app)"
    // Words like "app" and "tests" are everyday words too, so they need a verb only code has, or nothing after them.
    return t.range(of: #"^(fix|refactor|debug|implement|look into|investigate|review|add|remove|update|run|rename|clean up|write)\b.*\b\#(sure)\b"#, options: .regularExpression) != nil
      || t.range(of: #"^(fix|refactor|debug|implement)\b.*\b\#(maybe)\b|^(run|update|review) (the |all the |my )?(unit )?\#(maybe)$"#, options: .regularExpression) != nil
  }

  private static func named(_ said: String, _ names: [String]) -> String? {
    func words(_ s: String) -> Set<String> {
      Set(normalize(s).split(separator: " ").map(String.init)).subtracting(["my", "the", "a", "to", "code", "on"])
    }
    let w = words(said)
    return names.map { ($0, words($0).intersection(w).count) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
  }

  /// "The first one", "Keep it", or whatever they actually said.
  static func match(_ said: String, _ options: [String]) -> String {
    let t = normalize(said)
    if let exact = options.first(where: { normalize($0) == t }) { return exact }
    let ordinals = [["first", "one", "1"], ["second", "two", "2"], ["third", "three", "3"], ["fourth", "four", "4"]]
    for (i, words) in ordinals.enumerated() where i < options.count {
      if words.contains(where: { w in ["", "the ", "option ", "number "].contains { t == $0 + w || t == $0 + w + " one" } }) { return options[i] }
    }
    if ["the last one", "last one", "the last"].contains(t), let last = options.last { return last }
    // "Don't send it" must never pick "Send", and "I don't know" isn't "No". Their own words go instead.
    let p = " " + plain(said) + " "
    if said.contains("?") || p.range(of: #" (no|not|never|don't|dont|won't|wouldn't|isn't|doesn't|wait|hold|before|if|would|what|who|why|how|does) "#, options: .regularExpression) != nil { return said }
    let close = options.filter { p.contains(" " + plain($0) + " ") }
    return close.count == 1 ? close[0] : said
  }
}
