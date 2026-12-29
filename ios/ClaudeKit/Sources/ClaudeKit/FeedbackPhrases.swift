import Foundation

// What people say to report a bug or an idea, and what they say while the report is up.

/// What someone says to a report that's up.
public enum FeedbackCommand: Sendable, Equatable {
  /// Yes to the text that's up.
  case log
  case answer(String)
  /// Nothing to add to the question.
  case skip
  case change(String)
  /// Listens for what should be different.
  case askWhat
  /// Not now. It's kept on the iPhone.
  case later
  /// Never mind the whole report.
  case drop
  /// On with it: back to what they were doing, or to the rest of the text.
  case goOn
  /// Only the rest of the text.
  case more
  /// A yes or a no while there's nothing to say it to.
  case tooSoon
  /// Not back there: home.
  case leave
}

extension VoiceRouter {
  /// "I found a bug", "I think there is a bug", "I have an idea for the app": the kind, and what else they said about it.
  /// `sure` is false when it could just as well be about the work that's going on. Nil when it's about something else.
  static func feedback(_ text: String, _ ctx: VoiceContext) -> (kind: FeedbackKind, said: String?, sure: Bool)? {
    opening(text, ctx).map { ($0.kind, $0.said, $0.sure) }
  }

  /// "I found a bug in the timer" says where, and not yet what's wrong with it.
  static func onlyOpens(_ said: String) -> Bool { opening(said, VoiceContext()).map { !$0.told } ?? false }

  /// Whether `said` is the beginning of `all`, or all of it. The end of a sentence can arrive again after it was understood.
  public static func isStart(_ said: String, of all: String) -> Bool { plain(all).hasPrefix(plain(said)) }

  /// `told` is false while they still have to say what's wrong.
  private static func opening(_ text: String, _ ctx: VoiceContext) -> (kind: FeedbackKind, said: String?, sure: Bool, told: Bool)? {
    guard !ctx.notFeedback else { return nil }
    let t = plain(text)
    // "No, there's a bug in it" says no to what's up.
    let lead = "((claude|hey|ok|okay|so|well|oh|um|uh|wait|hold on|hang on|actually|also|by the way|btw|sorry|yeah|yes|listen|and|but|please|can you|could you|i want to|i'd like to|i would like to|i need to|let me|let's)\\b ?)*"
    let sounds = "((i|we) (just )?(think|believe|guess|feel like|noticed|noticed that)|(i'm|i am) pretty sure|(it )?(looks|seems|feels) like|maybe|apparently|probably)( that)?"
    let one = "(a|an|another|one more|some kind of|some sort of|some)( (little|small|tiny|minor|big|weird|strange|odd|possible|new|real|serious|annoying))*"
    let there = "(there's|there is|there might be|there may be|there must be|there seems to be|this is|that's|that is|that was|this was|it's|this looks like|that looks like|this might be|that might be|this could be|that could be|here's|we have|we've got|you have|you've got)( (probably|definitely|clearly|actually|maybe|just))?"
    let found = "(i|we|i've|we've|i have|i think i|i think i've|i think we)( (just|also|think i))* ?(found|find|hit|have|had|got|see|saw|noticed|spotted|discovered|ran into|came across|want to report|need to report)"
    let log = "(report|log|file|submit|note down|write up|open)"
    let bug = "(bug|glitch)", idea = "(idea|suggestion|feature request|feature idea|bit of feedback|feedback)"
    func starts(_ p: String) -> String? {
      t.range(of: "^\(lead)(\(p))(?= |$)", options: .regularExpression).map { t[$0.upperBound...].trimmingCharacters(in: .whitespaces) }
    }
    let kind: FeedbackKind, rest: String
    if let r = starts("(\(sounds) )?(\(there)|\(found)) \(one) \(bug)|\(sounds) \(one) \(bug)|\(log) (\(one) |(this|that)( as)?( a)? |it as a |the )?\(bug)|bug report|\(bug)$") { (kind, rest) = (.bug, r) }
    // A problem is only one of the app when they say so.
    else if let r = starts("(\(sounds) )?(\(there)|\(found)) \(one) (problem|issue)|\(log) (\(one) |(this|that)( as)?( a)? )?(problem|issue)|(something's|something is) (wrong|broken|off|not right|not working)"),
            r.range(of: "^(with|in|on) \(Self.thisApp)\\b", options: .regularExpression) != nil { (kind, rest) = (.bug, r) }
    else if let r = starts("(\(sounds) )?(\(found)|here's|here is|there's) (\(one) )?(\(idea))|\(log) (\(one) |(this|my) |this as an )?(\(idea))|(give|leave|send) (you )?(\(one) |my )?feedback|(feature request|feedback)$") { (kind, rest) = (.idea, r) }
    else { return nil }

    func has(_ p: String, in s: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
    // It could be about their work, or about what a meeting is about.
    let doubt = busy(ctx) || ctx.assistantOn
    // A bug bite, a bug report form.
    if rest.range(of: "^(bites?|bounty|spray|list|tracker|hunt|report|form|fix(es)?)\\b", options: .regularExpression) != nil { return nil }
    if rest.isEmpty || rest.range(of: "^(please|claude|for you|to (log|report|file|share|add|tell you about)|i (want|need|would like|'d like) to (log|report|file|share)( it)?|now|again)$", options: .regularExpression) != nil {
      // "Send my feedback" may be for whoever the job up there works with.
      return doubt && has("^\(lead)(give|leave|send) (?!you )", in: t) ? (kind, text, false, false) : (kind, nil, true, false)
    }
    // "…in the shop project", "…for my presentation": not this app.
    if let r = rest.range(of: "^(with|in|on|for|about|to|of) ", options: .regularExpression) {
      let about = String(rest[r.upperBound...])
      if has("^my (own )?(app|interface)\\b", in: about) { return nil }
      if has("^(\(Self.wholeApp))( please)?$", in: about) { return (kind, nil, true, false) }
      // Their own app has settings and a menu too. Nobody else's has a wristband.
      let certain = has("^\(Self.surelyThis)\\b", in: about) || has("\\b(\(Self.onlyHere))\\b", in: about)
      if !certain, !has("^\(Self.thisApp)\\b", in: about) {
        if has("^your\\b", in: about) { return (kind, text, !doubt && !ctx.codeReady, !has("^your [a-z]+( [a-z]+)?$", in: about)) }
        // "Here" and "this" could be the work that's up.
        return has("^(this|that|it|here|there)\\b", in: about) && busy(ctx) ? (kind, text, false, true) : nil
      }
      // "The app's checkout", "the screen on my laptop", "the app I'm building".
      let whose = ctx.codeReady && has("^\(Self.thisApp)'s\\b", in: about) || has("^\(Self.thisApp) \(Self.elsewhere)", in: about)
      return (kind, text, certain || !doubt && !whose, !has("^(\(Self.thisApp)|\(Self.surelyThis))( app)?( please)?$", in: about))
    }
    if has(#"^(here|there)( (too|again))?$"#, in: rest) { return (kind, nil, true, false) }
    // "There's a bug, fix it" is an order. "I have an idea, make slides about it" is another one.
    if rest.range(of: #"^(so |and |now |then |please |can you |could you |would you )*(fix|debug|look into|investigate|solve|repair)\b"#, options: .regularExpression) != nil, busy(ctx) || ctx.codeReady { return nil }
    if kind == .idea, rest.range(of: #"^(so |and |now |then |please |can you |could you |let's )*(set|start|make|create|remind|remember|add|build|draft|write|put|turn|open|show|take|ask|tell|have|get|give|send|look)\b"#, options: .regularExpression) != nil {
      var later = ctx
      later.notFeedback = true
      switch route(rest, later) { case .ask, .followUp, .code, .agent, .look, .lookIsOff, .answer, .confirmByTap: break; default: return nil }
    }
    if has("\\b(\(Self.onlyHere))\\b", in: rest) { return (kind, text, true, true) }
    // In a meeting, "Claude, there's a bug in how we bill, what do I say?" is for Assistant.
    if ctx.assistantOn, !has("\\b(this app|\(Self.mostlyHere))\\b", in: rest) { return nil }
    return (kind, text, !(doubt || ctx.codeReady && !has("\\b(\(Self.alsoHere)|\(Self.mostlyHere))\\b", in: rest)), true)
  }

  /// There's work up that a bug could be in.
  private static func busy(_ ctx: VoiceContext) -> Bool { ctx.runUp || ctx.onCode || ctx.draftOpen || ctx.planUp }

  /// This app, or a part of it, as the thing that has the bug.
  private static let thisApp = "((the|this|your|these|my|claude's|claude|meta|iphone|phone|smart) )*(app|glasses|claude|claude app|glasses app|screen|display|home screen|menu|wearable|mic|microphone|voice|speech|listening|timers?|reminders?|settings|chat|assistant|agents? (screen|list|page)|code (mode|screen|page)|interface|wristband|neural band|band|you|yourself|how you|the way you|what you)"
  /// All of it, so there's nothing in the name to go by.
  private static let wholeApp = "((the|this|your|these|my|claude's|claude|meta|iphone|phone|smart) )*(app|glasses|claude|claude app|glasses app|interface|wearable|you|yourself)( app)?|this (screen|display)"
  /// Even with their own work up, nothing there is called this.
  private static let surelyThis = "(((the|this|these|my|claude's|meta|smart) )*(glasses|glasses app|claude app|wearable|wristband|neural band|mic|microphone)|your (voice|mic|microphone|hearing|glasses))"
  /// Whose it is, right after that.
  private static let elsewhere = "(((that|which) )?(i|i'm|i am|i've|we|we're|we are|we've) (just )?(building|making|working|writing|developing|coding|designing|testing|wrote|made|built|bought|shipped)\\b|(on|of|in|for|from|at) (my|our|his|her|their|a|an|the|this|work|school)\\b(?! ((smart|meta|ray ban) )*(glasses|iphone|phone|app|claude|display|home|wristband|settings|chat|assistant|agents|code|screen)\\b))"
  /// Words nobody says about their own project.
  private static let onlyHere = "glasses|claude app|neural band|wristband|hands free|your voice|you (misheard|didn't hear|never heard|stopped (talking|listening|reading))|my (glasses|wrist)|in my eye|the lens"
  /// Claude on the glasses, unless a job is up: "you" is the job then, and it may be making something that swipes.
  private static let mostlyHere = "pinch(ed|ing)?|swip(e|ed|ing)|you (said|say|didn't|did not|don't|stopped|stop|keep|kept|froze|heard|never|answered|cut)"
  /// Parts of this app. A project can have some of these too, but with none of its work up, this app is meant.
  private static let alsoHere = "app|screen|display|timers?|reminders?|answers?|microphone|voice|battery|text size|font|notifications?|assistant|agents?|memory"

  /// Reads what's said while a report is up. Nil when it's about something else.
  public static func feedback(_ said: String, at report: FeedbackReport) -> FeedbackCommand? {
    let text = said.trimmingCharacters(in: .whitespacesAndNewlines), t = normalize(text), whole = plain(text)
    func has(_ p: String) -> Bool { whole.range(of: "^(\(p))$", options: .regularExpression) != nil }
    let please = "( please| now| then| claude)*"
    // With nobody to write it, "Continue?" is up as well.
    if report.isSettled || report.isParked {
      if report.isParked, has("(no )?(drop|scrap|delete|cancel|throw away) (it|this|that|the report)\(please)") { return .drop }
      if has("((yes|yeah|yep|sure|ok|okay|alright|great|good|perfect|cool|thanks|thank you|please|continue|carry on|go on|keep going|resume|go back|back|back to it|let's (continue|go on|go back|keep going)|take me back|unpause|do that|go ahead)( |$))+\(please)") { return .goOn }
      if has("(no|nope|nah)( thanks| thank you)?|(no )?(i'm done|that's all|that's it|stop|home|go home|never mind|nevermind|not now|later)\(please)") { return .leave }
      return nil
    }
    if let options = report.stage == .asking ? report.question?.options : nil, let exact = picked(said, from: options) { return .answer(exact) }
    if has("(no )?(never mind|nevermind|forget (it|this|that|about it)|cancel( it| this| that| the report)?|drop (it|this|that)|scrap (it|this|that)|throw it away|delete (it|this|that|the report)|(don't|do not) (log|post|send|file|report) (it|this|that)|stop)\(please)") { return .drop }
    if has("(not now|later|not yet|maybe later|hold on|wait|(keep|save|do) (it|this|that) (for )?later)\(please)") { return .later }
    if has("((yes|yeah|yep|ok|okay|sure) )*(let's )?(continue|carry on|go on|keep going|move on|resume)( (meanwhile|with (it|that|this|what i was doing)))?\(please)") { return .goOn }
    let log = "(log|post|send|file|submit|report|publish)( (it|this|that|the report))?( to github| on github| in)?"
    let yes = "(yes|yeah|yep|ok|okay|sure|alright|perfect|great|good|sounds good|looks good|that works|that's (good|right|fine|it))"
    switch report.stage {
    case .sorting, .telling: return isNewQuestion(t) && text.hasSuffix("?") ? nil : .answer(text)
    case .asking:
      if has("(just )?\(log)( like that| as it is| anyway)?\(please)|(that's|that is) (all|it|everything)|nothing( else)?|skip( it| this| that)?|i (don't|do not) (know|remember)|(i'm )?not sure|no idea|(it )?doesn't matter|you decide") { return .skip }
      return isNewQuestion(t) && text.hasSuffix("?") ? nil : .answer(match(text, report.question?.options ?? []))
    case .writing:
      if has("(\(yes) ?)+\(please)") || has("(\(yes) )*\(log)\(please)") || has("(no|nope|nah)\(please)") { return .tooSoon }
      return isNewQuestion(t) ? nil : .change(text)
    default: break
    }
    if has("(show me |read )?(more|the rest)|read on") { return .more }
    if has("(\(yes) )*(and |just |please |you can )*\(log)( like that| as it is)?\(please)") || has("(\(yes) ?)+\(please)") || has("(\(yes) )*(go ahead|do it|go for it)\(please)") { return .log }
    if has("no|nope|nah|change( it| this| that| something)?|make (a|some) changes?|i want (a|some) changes?|not (quite|like that|right)|that's (not right|wrong|not it)|redo( it)?|try again|(edit|adjust|revise|fix)( it| the text)?|different") { return .askWhat }
    return isNewQuestion(t) ? nil : .change(text)
  }

  /// Whether it's about this app, when they were asked that. Nil when they said something else.
  public static func aboutThisApp(_ said: String) -> Bool? {
    let t = plain(said), more = "( (please|claude|thanks))*"
    let yes = "(yes|yeah|yep|yup|sure|correct|right|exactly|it is|ok|okay)", no = "(no|nope|nah|not really|it isn't|it's not|neither)"
    let app = "((it's|it is|that's|this is) )?((a|the) (bug|problem|glitch|idea) )?((about|in|with|for|on) )?(the|this|your) (glasses|glasses app|app|claude app|claude|screen|display)( app)?"
    let work = "((it's|it is|that's|this is) )?((about|in|with|for|on) )?((my|the|our) )?(own )?(work|project|code|job|website|site|session|task)"
    if t.range(of: "^\(yes)( \(yes))*\(more)$|^((\(yes)|no) )*\(app)\(more)$", options: .regularExpression) != nil { return true }
    if t.range(of: "^\(no)( \(no))*\(more)$|^(\(no) )*\(work)\(more)$", options: .regularExpression) != nil { return false }
    return nil
  }

  /// Anything can be a change to a report, or an answer. But "set a timer" and "go home" mean the same as always.
  public static func means(_ route: VoiceCommand, ratherThan c: FeedbackCommand, said: String) -> Bool {
    switch c {
    case .change(let text): means(route, ratherThan: PlanCommand.change(text), said: said)
    case .answer(let text): means(route, ratherThan: PlanCommand.answer(text), said: said)
    default: false
    }
  }
}

extension VoiceCommand {
  /// What kind of thing this was, for the steps before a bug. Only the kind: what they said stays out of it.
  public var step: String? {
    switch self {
    case .approve(let yes): yes ? "allowed something" : "denied something"
    case .confirmByTap, .readFirst: "said yes to something"
    case .help: "asked what to say"
    case .showLast: "asked for the last answer"
    case .readAloud: "asked to have it read out"
    case .voice(let on): "turned the voice \(on ? "on" : "off")"
    case .textSize: "changed the text size"
    case .lookIsOff: "asked about something in view, with Look off"
    case .keepGoing: "let Assistant go on"
    case .remind(let r): r.timer ? "set a timer" : "set a reminder"
    case .cancelReminder: "cancelled a reminder"
    case .reminderDone, .reminderAgain: "answered a reminder"
    case .offer: "answered an offer"
    case .quiet: "asked for quiet"
    case .saveAnswer: "saved an answer"
    case .newChat: "started a new chat"
    case .missed: "asked what they missed"
    case .rememberSeen, .remember: "had something remembered"
    case .away: "said where they are"
    case .todo, .finished: "changed the to-do list"
    case .forget: "had something forgotten"
    case .undo: "undid something"
    case .brief: "asked for a briefing"
    case .answer: "answered a question"
    case .ask: "asked Claude something"
    case .look: "asked about something in view"
    case .agent: "gave an agent a job"
    case .code: "gave Claude Code a job"
    case .followUp: "told a job something"
    case .switchTo: "switched to another computer"
    case .switchPlace: "switched between Local and Remote"
    case .assistant: "started Assistant"
    case .wrapUp: "wrapped up Assistant"
    case .capture: "added a photo to the notes"
    case .nudge: "asked what to say in a meeting"
    case .make: "asked for a document"
    case .project: "said something to a project"
    case .stop: "said stop"
    case .home, .next, .back, .showAgents, .showCode, .nextSession, .openSession, .whichSession, .view: "moved between screens by voice"
    case .dictate: "started a long message"
    case .tellSession: "told a session something"
    case .stopSession: "stopped a session"
    case .feedback: nil
    }
  }
}
