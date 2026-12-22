import Foundation

/// A company look for work files. The colors go to agents inside the design skill, and to Cowork as words.
public struct Brand: Codable, Sendable, Equatable {
  public var name: String
  /// Main color, and the dark one behind covers. Six hex digits each.
  public var accent: String
  public var dark: String
  /// The rest of the design kit's colors. See `THEMES` in Studio/style.py.
  public var more: [String: String]
  /// An npm package the company publishes with its logo in it, used until the wearer adds a logo.
  public var logoPackage: [String: String]?

  public init(name: String, accent: String, dark: String, more: [String: String] = [:], logoPackage: [String: String]? = nil) {
    self.name = name
    self.accent = accent
    self.dark = dark
    self.more = more
    self.logoPackage = logoPackage
  }

  /// Colors from Salesforce's published Lightning Design System, and the logo blue from the logo file in it.
  /// Salesforce's own fonts are licensed, so files use Arial unless they're built from the company template.
  public static let salesforce = Brand(
    name: "Salesforce", accent: "0176D3", dark: "001639",
    more: ["accent2": "00A1E0", "ink": "001639", "surface": "EEF4FF", "quiet": "AACBFF", "muted": "5C5C5C", "motif": "hills"],
    logoPackage: ["name": "@salesforce-ux/design-system", "path": "assets/images/logo.svg"])

  /// What the wearer already said about it: true for work, false for personal, nil if it's anyone's guess.
  public func isWork(_ said: String) -> Bool? {
    let t = " " + said.lowercased().map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") + " "
    let kinds = "(decks?|slides?|presentation|docs?|documents?|flyers?|posters?|one pagers?|handout|brochure|infographic|invitation)"
    if t.range(of: #" (personal|(not|isn't) (a |for )?(my )?work|for (home|fun|myself)) "#, options: .regularExpression) != nil { return false }
    // Speech recognition may hear "sales force".
    let company = name.lowercased()
    if t.contains(" \(company) ") || company.count > 7 && t.replacingOccurrences(of: " ", with: "").contains(company) { return true }
    if t.range(of: " ((for|at|from) (my )?work|work \(kinds)) ", options: .regularExpression) != nil { return true }
    return nil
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
    fingerprint([brand.name, brand.accent, brand.dark, brand.more.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined(),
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
