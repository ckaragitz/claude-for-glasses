import ClaudeKit
import Foundation

// The work brand's colors live in settings. Its logo and template are files kept only on this iPhone,
// and in the wearer's own Anthropic account once an agent makes something for work with them.

enum BrandFile: String { case logo = "logo.png", pptx = "template.pptx", potx = "template.potx" }

extension AppModel {
  private static func url(_ f: BrandFile) throws -> URL {
    let fm = FileManager.default
    var dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("brand")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var v = URLResourceValues()
    v.isExcludedFromBackup = true
    try? dir.setResourceValues(v)
    return dir.appendingPathComponent(f.rawValue)
  }

  func brandFile(_ f: BrandFile) -> Data? { (try? Self.url(f)).flatMap { try? Data(contentsOf: $0) } }

  /// Everything an agent gets with the design kit. Nil without a work brand.
  var brandKit: BrandKit? {
    guard let brand = settings.workBrand else { return nil }
    let potx = brandFile(.potx)
    return BrandKit(brand, logo: brandFile(.logo), template: potx ?? brandFile(.pptx), isPotx: potx != nil)
  }

  /// Pass nil to remove the file.
  func setBrandFile(_ f: BrandFile, _ data: Data?) throws {
    let url = try Self.url(f)
    if let data {
      #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      #else
      try data.write(to: url, options: .atomic)
      #endif
    } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    dropBrandSkill()
    rebuildEngines()
  }

  /// Takes the company's files back out of the wearer's Anthropic account. The next work job adds the current ones.
  func dropBrandSkill() {
    guard var s = agentSetup, let id = s.brandId else { return }
    s.brandId = nil
    s.brandPrint = nil
    agentSetup = s
    clean([RemoteItem(.skill, id)])
  }

  func setTemplate(_ data: Data?, isPotx: Bool = false) throws {
    if let data {
      guard data.starts(with: [0x50, 0x4B]) else { throw CodeModeError("That isn't a PowerPoint file.") }
      guard data.count <= 20_000_000 else { throw CodeModeError("That's over 20 MB. In PowerPoint, compress its pictures and try again.") }
    }
    try setBrandFile(.potx, isPotx ? data : nil)
    try setBrandFile(.pptx, isPotx ? nil : data)
  }

  func removeWorkBrand() throws {
    for f in [BrandFile.logo, .pptx, .potx] { try setBrandFile(f, nil) }
    settings.workBrand = nil
  }
}
