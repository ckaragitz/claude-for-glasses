import Foundation

/// The design skill in `Studio/`. It's uploaded once to the wearer's own Anthropic account, so
/// agents build from tested layouts and check their own work instead of starting from scratch.
enum Studio {
  static let name = "glasses-studio"

  /// Every file of the skill, with the path it's uploaded under.
  static func files(_ brand: BrandKit? = nil) -> [(path: String, data: Data)] {
    guard let folder = Bundle.module.url(forResource: "Studio", withExtension: nil),
      let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
    return names.sorted().filter { $0.contains(".") && !$0.hasPrefix(".") }.compactMap { n in
      (try? Data(contentsOf: folder.appendingPathComponent(n))).map { ("\(name)/\(n)", $0) }
    } + (brand?.files() ?? [])
  }
}

/// What a separate reviewer on Anthropic's side checks before the wearer hears "it's ready".
/// `nil` for open-ended work, which has no single finished file to check.
public func makeRubric(_ kind: Handoff, brand: Brand? = nil) -> String? {
  let look = brand.map { "\n- It uses the \($0.name) brand theme or company template throughout. Any logo is the official file, not stretched, recolored or redrawn." } ?? ""
  let shared = """
    - Every number, name, date and quote comes from the request, the notes, or a source the agent read. Nothing is invented, and there is no placeholder text.
    - Totals add up, and a fact that appears twice is the same both times.
    - The wording is plain, specific and free of typos. No buzzwords, no emoji.
    - The agent looked at a picture of every page or slide after its last change, and nothing is cut off, overlapping, crowded or oddly empty.
    - The builder's last run listed no problem that was left unexplained.\(look)
    """
  switch kind {
  case .slides: return """
    # A finished PowerPoint deck
    - Exactly one .pptx file is in /mnt/session/outputs/, named after the topic.
    - Slide titles, read in order, tell the whole story. Each makes a point rather than naming a topic, and none ends in a period.
    - Each slide has one idea and few words: about 30 or fewer, unless it's meant to be read alone.
    - Ideas are shown, not just listed: data is a native chart or big number, order is a timeline, choices are a comparison.
    - Layouts vary, and no slide is a title over plain bullets.
    - Every slide except the cover and section breaks has speaker notes, written the way a person would say them.
    - It ends with a clear ask or next steps, if the notes support one.
    \(shared)
    """
  case .document: return """
    # A finished Word document
    - Exactly one .docx file is in /mnt/session/outputs/, named after the topic.
    - The answer, or what's needed from the reader, is on the first half page.
    - It uses real Word headings, lists and tables. Headings say something specific.
    - Paragraphs are short. Lists are used only for real lists.
    - No heading is stranded at the bottom of a page, and no table is split from its introduction.
    - Length and tone suit the kind of document. A letter looks like a letter, not a report.
    \(shared)
    """
  case .design: return """
    # A finished one-page design
    - Exactly one finished .pdf or .png is in /mnt/session/outputs/, named after the topic, and a PDF has one page.
    - One element clearly dominates, and the main message can be read in three seconds.
    - The essentials are all there: what it is, and when, where and what to do next if the request gives them.
    - Text is easy to read against its background and at the size it will be seen.
    - Everything lines up on shared edges, with generous margins.
    \(shared)
    """
  case .agent, .cowork: return nil
  }
}
