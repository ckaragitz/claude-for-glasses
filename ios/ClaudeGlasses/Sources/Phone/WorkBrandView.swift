import ClaudeKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings → My Claude → Work brand.
struct WorkBrandView: View {
  @Environment(AppModel.self) private var model
  @State private var name = ""
  @State private var accent = Color.blue
  @State private var dark = Color.black
  @State private var logo: UIImage?
  @State private var hasTemplate = false
  @State private var adding: Adding?
  @State private var picking = false
  @State private var problem: String?
  private enum Adding { case logo, template }

  var body: some View {
    Form {
      if let brand = model.settings.workBrand {
        Section {
          preview(brand).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        } footer: {
          SwiftUI.Text("When you ask for slides, a document or a flyer, Claude asks “Work or personal?” Say “work deck” or “\(brand.name)” and it won't need to.")
        }
        Section {
          Button { pick(.template) } label: { row("rectangle.on.rectangle.angled", "PowerPoint template", hasTemplate ? "Added. Work decks are built from it" : "Best results. Add your company's official one") }
          if hasTemplate { Button("Remove template", role: .destructive) { attempt { try model.setTemplate(nil) } } }
          Button { pick(.logo) } label: { row("seal", "Logo", logo != nil ? "Added" : brand.logoPackage != nil ? "Using the symbol \(brand.name) publishes" : "A PNG with a clear background is best") }
          if logo != nil { Button("Remove logo", role: .destructive) { attempt { try model.setBrandFile(.logo, nil) } } }
        } header: { SwiftUI.Text("Official files") } footer: {
          SwiftUI.Text("Kept on this iPhone, and added to your own Anthropic account when an agent makes something for work. Personal jobs never get them, and removing them here removes them there. Check that your company is fine with that. Cowork on your Mac doesn't get these files, so add them there too.")
        }
      } else {
        Section {
          Button { model.settings.workBrand = .salesforce; load() } label: { row("cloud.fill", "Salesforce", "Colors from its published design system") }
        } header: { SwiftUI.Text("Ready to use") }
      }
      Section {
        TextField("Company name", text: $name).autocorrectionDisabled()
        ColorPicker("Main color", selection: $accent, supportsOpacity: false)
        ColorPicker("Dark color, for covers", selection: $dark, supportsOpacity: false)
        Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
      } header: { SwiftUI.Text(model.settings.workBrand == nil ? "Or set up another" : "Name and colors") }
      if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      if model.settings.workBrand != nil {
        Button("Remove work brand", role: .destructive) { attempt { try model.removeWorkBrand() } }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Work brand").navigationBarTitleDisplayMode(.inline)
    .onAppear { load() }
    .fileImporter(isPresented: $picking, allowedContentTypes: adding == .logo ? [.png, .jpeg] : ["pptx", "potx"].compactMap { UTType(filenameExtension: $0) }) { result in
      attempt { try add(result.get()) }
    }
  }

  private func preview(_ b: Brand) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      if let logo { SwiftUI.Image(uiImage: logo).resizable().scaledToFit().frame(height: 26) }
      SwiftUI.Text("Your next \(b.name) deck").font(.title2.bold()).foregroundStyle(.white)
      Capsule().fill(Color(hex: b.accent)).frame(width: 54, height: 6)
    }
    .frame(maxWidth: .infinity, alignment: .leading).padding(22)
    .background(Color(hex: b.dark), in: RoundedRectangle(cornerRadius: 16))
  }

  private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      SwiftUI.Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 28)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(title).font(.body.weight(.semibold)).foregroundStyle(.white)
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
      }
    }
  }

  private func pick(_ what: Adding) { adding = what; picking = true }

  private func attempt(_ work: () throws -> Void) {
    problem = nil
    do { try work() } catch { problem = (error as? CodeModeError)?.description ?? error.localizedDescription }
    load()
  }

  private func load() {
    logo = model.brandFile(.logo).flatMap(UIImage.init(data:))
    hasTemplate = model.brandFile(.pptx) != nil || model.brandFile(.potx) != nil
    guard let b = model.settings.workBrand else { return }
    name = b.name
    accent = Color(hex: b.accent)
    dark = Color(hex: b.dark)
  }

  private func add(_ url: URL) throws {
    let allowed = url.startAccessingSecurityScopedResource()
    defer { if allowed { url.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: url)
    guard adding == .logo else { return try model.setTemplate(data, isPotx: url.pathExtension.lowercased() == "potx") }
    guard let image = UIImage(data: data) else { throw CodeModeError("That picture couldn't be read.") }
    let scale = min(1, 1600 / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    try model.setBrandFile(.logo, UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) })
  }

  private func save() {
    problem = nil
    guard let a = accent.rgb, let d = dark.rgb else { return }
    guard 0.2126 * d.r + 0.7152 * d.g + 0.0722 * d.b < 0.35 else { problem = "Pick a darker color for covers, so white titles stand out."; return }
    let n = name.trimmingCharacters(in: .whitespaces)
    // Only the preset knows its company's other colors and logo.
    var b = model.settings.workBrand.flatMap { $0.name == n ? $0 : nil } ?? Brand(name: n, accent: "", dark: "")
    b.accent = a.hex
    b.dark = d.hex
    model.settings.workBrand = b
  }
}

private struct RGB {
  var r, g, b: Double
  var hex: String { [r, g, b].map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined() }
}

private extension Color {
  init(hex: String) {
    let v = UInt32(hex, radix: 16) ?? 0
    self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
  }
  var rgb: RGB? {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
    return UIColor(self).getRed(&r, green: &g, blue: &b, alpha: nil) ? RGB(r: r, g: g, b: b) : nil
  }
}
