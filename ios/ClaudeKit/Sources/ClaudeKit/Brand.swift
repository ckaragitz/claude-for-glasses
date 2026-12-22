import Foundation

/// A look for finished files: a company, a client, a club. The colors go to agents inside the design skill,
/// and to Cowork as words.
public struct Brand: Codable, Sendable, Equatable, Identifiable {
  /// Names its files on the iPhone and its skill in the wearer's account, so it can be renamed.
  public let id: String
  public var name: String
  /// Main color, and the dark one behind covers. Six hex digits each.
  public var accent: String
  public var dark: String
  /// The one they mean by "work". At most one is.
  public var isWork: Bool
  /// The rest of the design kit's colors. See `THEMES` in Studio/style.py.
  public var more: [String: String]
  /// An npm package the company publishes with its logo in it, used until the wearer adds a logo.
  public var logoPackage: [String: String]?

  /// The one brand there was before there could be several.
  public static let firstId = "work"

  public init(id: String = UUID().uuidString, name: String, accent: String, dark: String, isWork: Bool = false,
              more: [String: String] = [:], logoPackage: [String: String]? = nil) {
    self.id = id
    self.name = name
    self.accent = accent
    self.dark = dark
    self.isWork = isWork
    self.more = more
    self.logoPackage = logoPackage
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? Self.firstId
    name = try c.decode(String.self, forKey: .name)
    accent = try c.decode(String.self, forKey: .accent)
    dark = try c.decode(String.self, forKey: .dark)
    isWork = try c.decodeIfPresent(Bool.self, forKey: .isWork) ?? (id == Self.firstId)
    more = try c.decodeIfPresent([String: String].self, forKey: .more) ?? [:]
    logoPackage = try c.decodeIfPresent([String: String].self, forKey: .logoPackage)
  }

  /// Colors from Salesforce's published Lightning Design System, and the logo blue from the logo file in it.
  /// Salesforce's own fonts are licensed, so files use Arial unless they're built from the company template.
  public static let salesforce = Brand(
    id: "salesforce", name: "Salesforce", accent: "0176D3", dark: "001639", isWork: true,
    more: ["accent2": "00A1E0", "ink": "001639", "surface": "EEF4FF", "quiet": "AACBFF", "muted": "5C5C5C", "motif": "hills"],
    logoPackage: ["name": "@salesforce-ux/design-system", "path": "assets/images/logo.svg"])

  /// Why this can't be a brand's name, or nil if it can. Names are how they're picked out loud.
  public static func problem(withName name: String, others: [Brand]) -> String? {
    let n = plain(name)
    if n.isEmpty { return "Give it a name you can say." }
    if ["work", "personal", "no brand", "none", "plain", "brand", "deck"].contains(n) { return "\u{201C}\(name)\u{201D} means something else to Claude. Try the company or group's name." }
    if others.contains(where: { plain($0.name) == n }) { return "You already have a kit called \(name)." }
    return nil
  }

  /// Lowercase words with single spaces, the way speech recognition might write them.
  static func plain(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "'s", with: "s")
      .map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ")
  }
}

/// Which look a file should have, going by what they said.
public enum BrandChoice: Sendable, Equatable {
  case use(Brand)
  /// They said it's personal, or not to use one.
  case none
  /// It's anyone's guess.
  case unclear

  static let kinds = "(decks?|slides?|slideshow|presentations?|docs?|documents?|flyers?|posters?|one pagers?|handouts?|brochures?|infographics?|invitations?)"

  public init(_ said: String, from brands: [Brand]) {
    let t = " " + Brand.plain(said) + " "
    func has(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
    if has(#" (personal|for (home|fun|myself)|no (brand|branding|logo)|without (a |any |the |my )?(brand|branding|logo)|unbranded) "#) { self = .none; return }

    // Longest name first, so "Acme Labs" isn't taken for "Acme".
    var rest = t, named: [Brand] = [], ruledOut = false
    for b in brands.sorted(by: { Brand.plain($0.name).count > Brand.plain($1.name).count }) {
      // Speech recognition may split a long name in two ("sales force") or add an s ("Acme's").
      let n = Brand.plain(b.name)
      let word = n.count > 7 && !n.contains(" ") ? n.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: " ?") : NSRegularExpression.escapedPattern(for: n)
      let name = " \(word)s?(?= )"
      if rest.range(of: " (not|isn't|without)( a| an| for| from| the| my| in| using)*\(name)", options: .regularExpression) != nil { ruledOut = true }
      else if rest.range(of: name, options: .regularExpression) != nil { named.append(b) }
      rest = rest.replacingOccurrences(of: name, with: " \u{00B7}", options: .regularExpression)
    }
    if named.count == 1 { self = .use(named[0]); return }
    if named.count > 1 { self = .unclear; return }
    if has(" (not|isn't) (a |for )?(my )?work ") { self = .none; return }
    if let work = brands.first(where: \.isWork), !ruledOut, has(" ((for|at|from) (my )?work|work \(Self.kinds)) ") { self = .use(work); return }
    self = ruledOut && brands.count == 1 ? .none : .unclear
  }

  /// What to ask when it's unclear. The glasses show four choices, so the way out is always one of them.
  /// The rest are on the phone, and can be said.
  public static func question(for brands: [Brand]) -> (text: String, options: [String]) {
    if brands.count == 1, brands[0].isWork { return ("Is this for work or personal?", ["Work", "Personal"]) }
    var names = brands.map(\.name)
    names.insert("No brand", at: min(3, names.count))
    return ("Which look should it have?", names)
  }

  /// Reads the answer to that. `also` is anything they said beyond it ("for school"), which is worth passing on.
  public static func answer(_ text: String, from brands: [Brand]) -> (brand: Brand?, also: String?) {
    let t = Brand.plain(text)
    if let b = brands.first(where: { Brand.plain($0.name) == t }) { return (b, nil) }
    if ["personal", "no brand", "none", "no"].contains(t) { return (nil, nil) }
    let work = brands.first(where: \.isWork)
    if t == "work", let work { return (work, nil) }
    switch BrandChoice(text, from: brands) {
    case .use(let b): return (b, text)
    case .none: return (nil, text)
    case .unclear: return (" \(t) ".contains(" work ") && !" \(t) ".contains(" not ") ? work : nil, text)
    }
  }
}

/// A brand with the files the wearer added on the phone.
public struct BrandKit: Sendable, Equatable {
  public var brand: Brand
  /// PNG.
  public var logo: Data?
  /// The company's PowerPoint template, and whether it's a .potx.
  public var template: Data?
  public var isPotx: Bool
  public init(_ brand: Brand, logo: Data? = nil, template: Data? = nil, isPotx: Bool = false) {
    self.brand = brand
    self.logo = logo
    self.template = template
    self.isPotx = isPotx
  }

  func files() -> [(path: String, data: Data)] {
    var theme = brand.more.mapValues { JSON.string($0) }
    theme["accent"] = .string(brand.accent)
    theme["dark"] = .string(brand.dark)
    var json: [String: JSON] = ["name": .string(brand.name), "theme": .object(theme)]
    if let p = brand.logoPackage { json["logo_package"] = .object(p.mapValues { .string($0) }) }
    var out = [(path: "\(Studio.name)/brand/brand.json", data: (try? JSON.object(json).encoded()) ?? Data())]
    if let logo { out.append(("\(Studio.name)/brand/logo.png", logo)) }
    if let template { out.append(("\(Studio.name)/brand/template.\(isPotx ? "potx" : "pptx")", template)) }
    return out
  }

  /// Changes when any of it does, so the skill is only uploaded again when it has to be.
  var print: String {
    // The design kit's version too, so an update to it reaches every brand's copy.
    fingerprint(["\(AgentSetup.currentRevision)", brand.name, brand.accent, brand.dark, brand.more.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined(),
                 brand.logoPackage?.sorted { $0.key < $1.key }.map(\.value).joined() ?? "", "\(isPotx)",
                 logo.map { fingerprint($0) } ?? "", template.map { fingerprint($0) } ?? ""].joined(separator: "|"))
  }
}

/// Asks one question first, then starts the real run with the answer and passes everything through.
public final class AskFirstRun: AgentRunning, @unchecked Sendable {
  public let id = UUID().uuidString
  public let title: String
  public let events: AsyncStream<HudEvent>
  private let out: AsyncStream<HudEvent>.Continuation
  private let question: Question
  private let begin: @Sendable (String) async throws -> (run: any AgentRunning, note: String?)
  private let state = State()

  private actor State {
    var run: (any AgentRunning)?
    private var answered = false
    private(set) var over = false
    func claim() -> Bool { defer { answered = true }; return !answered && !over }
    func set(_ r: any AgentRunning) { run = r }
    func end() { over = true }
  }

  public init(title: String, ask text: String, options: [String],
              then begin: @escaping @Sendable (String) async throws -> (run: any AgentRunning, note: String?)) {
    self.title = title
    self.begin = begin
    question = Question(id: "first", text: text, options: options)
    (events, out) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    out.yield(.question(question))
    out.yield(.phase(.waiting, "Has a question"))
  }

  public func answer(_ questionId: String, with text: String) async {
    if let run = await state.run { return await run.answer(questionId, with: text) }
    guard questionId == question.id, await state.claim() else { return }
    out.yield(.resolved(id: questionId, label: text))
    out.yield(.phase(.thinking, "Getting started"))
    do {
      let (run, note) = try await begin(text)
      // Dismissed while it was starting: don't leave it running.
      if await state.over { _ = await run.dismiss(); return }
      await state.set(run)
      if let note { out.yield(.note(note)) }
      Task { for await e in run.events { out.yield(e) } }
    } catch {
      out.yield(.error((error as? ClaudeAPIError)?.description ?? (error as? CodeModeError)?.description ?? error.localizedDescription, retryable: false))
    }
  }

  public func decide(_ approvalId: String, allow: Bool) async { await state.run?.decide(approvalId, allow: allow) }
  public func send(_ text: String) async {
    if let run = await state.run { await run.send(text) } else { await answer(question.id, with: text) }
  }
  public func interrupt() async {
    if let run = await state.run { return await run.interrupt() }
    await state.end()
    out.yield(.resolved(id: question.id, label: "Stopped by you"))
    out.yield(.done(stopReason: "interrupted", elapsedMs: 0))
  }
  public func dismiss() async -> Bool {
    await state.end()
    defer { out.finish() }
    return await state.run?.dismiss() ?? true
  }
  public func sessionId() async -> String? { await state.run?.sessionId() }
  public func download(_ file: MadeFile) async throws -> Data {
    guard let run = await state.run else { throw CodeModeError("There's nothing to download") }
    return try await run.download(file)
  }
}
