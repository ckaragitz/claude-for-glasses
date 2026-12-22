import ClaudeKit
import Foundation

// Each kit's name and colors live in settings. Its logo and template are files kept only on this iPhone,
// and in the wearer's own Anthropic account once an agent makes something with that kit.

enum BrandFile: String, CaseIterable { case logo = "logo.png", pptx = "template.pptx", potx = "template.potx" }

extension AppModel {
  private nonisolated static func folder(_ brand: String) throws -> URL {
    let fm = FileManager.default
    var dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("brand")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var v = URLResourceValues()
    v.isExcludedFromBackup = true
    try? dir.setResourceValues(v)
    // The first kit's files were here before there could be several, so that's where they stay.
    guard brand != Brand.firstId else { return dir }
    dir.appendPathComponent(brand)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  nonisolated static func brandFile(_ f: BrandFile, of brand: String) -> Data? {
    (try? folder(brand)).flatMap { try? Data(contentsOf: $0.appendingPathComponent(f.rawValue)) }
  }

  nonisolated static func hasBrandFile(_ f: BrandFile, of brand: String) -> Bool {
    (try? folder(brand)).map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(f.rawValue).path) } ?? false
  }

  /// Finds everything an agent gets with the design kit, when it needs it.
  var brandKits: @Sendable (String) -> BrandKit? {
    let brands = settings.brands
    return { id in
      guard let brand = brands.first(where: { $0.id == id }) else { return nil }
      let potx = Self.brandFile(.potx, of: id)
      return BrandKit(brand, logo: Self.brandFile(.logo, of: id), template: potx ?? Self.brandFile(.pptx, of: id), isPotx: potx != nil)
    }
  }

  /// Adds a kit, or changes the one with the same id.
  func saveBrand(_ brand: Brand) throws {
    if let problem = Brand.problem(withName: brand.name, others: settings.brands.filter { $0.id != brand.id }) { throw CodeModeError(problem) }
    var all = settings.brands
    if brand.isWork { for i in all.indices { all[i].isWork = false } }
    if let i = all.firstIndex(where: { $0.id == brand.id }) { all[i] = brand } else { all.append(brand) }
    settings.brands = all
  }

  /// Pass nil to remove the file.
  func setBrandFile(_ f: BrandFile, _ data: Data?, of brand: String) throws {
    let url = try Self.folder(brand).appendingPathComponent(f.rawValue)
    if let data {
      #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      #else
      try data.write(to: url, options: .atomic)
      #endif
    } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    dropBrandSkill(brand)
  }

  /// Takes a kit's files back out of the wearer's Anthropic account. The next job with it adds the current ones.
  private func dropBrandSkill(_ brand: String) {
    guard var s = agentSetup, let skill = s.brandSkills.removeValue(forKey: brand) else { return }
    agentSetup = s
    clean([RemoteItem(.skill, skill.skillId)])
    // The engine keeps its own copy of what's been uploaded.
    rebuildEngines()
  }

  func setTemplate(_ data: Data?, isPotx: Bool = false, of brand: String) throws {
    if let data {
      guard data.starts(with: [0x50, 0x4B]) else { throw CodeModeError("That isn't a PowerPoint file.") }
      guard data.count <= 20_000_000 else { throw CodeModeError("That's over 20 MB. In PowerPoint, compress its pictures and try again.") }
    }
    try setBrandFile(.potx, isPotx ? data : nil, of: brand)
    try setBrandFile(.pptx, isPotx ? nil : data, of: brand)
  }

  func removeBrand(_ id: String) throws {
    for f in BrandFile.allCases { try setBrandFile(f, nil, of: id) }
    if id != Brand.firstId { try? FileManager.default.removeItem(at: Self.folder(id)) }
    settings.brands.removeAll { $0.id == id }
  }
}
