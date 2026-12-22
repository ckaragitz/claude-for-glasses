import ClaudeKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings → My Claude → Brand kits.
struct BrandKitsView: View {
  @Environment(AppModel.self) private var model
  @State private var problem: String?

  var body: some View {
    Form {
      if !model.settings.brands.isEmpty {
        Section {
          ForEach(model.settings.brands) { b in
            NavigationLink { BrandKitView(brand: b) } label: { BrandCard(brand: b) }
          }
          .onMove { model.settings.brands.move(fromOffsets: $0, toOffset: $1) }
          .onDelete { gone in
            problem = nil
            for id in gone.map({ model.settings.brands[$0].id }) {
              do { try model.removeBrand(id) } catch { problem = error.localizedDescription }
            }
          }
        } footer: {
          SwiftUI.Text("Say a name and that's the look you get: “make a deck for \(example)”. If you don't, your glasses ask. They show the first three, so keep your favorites on top.")
        }
      }
      Section {
        NavigationLink { BrandKitView(brand: Brand(name: "", accent: "D97757", dark: "1F1E1D", isWork: !hasWork), isNew: true) } label: {
          row("plus.circle.fill", "New kit", "A company, a client, a club. A name and two colors is enough")
        }
        if !model.settings.brands.contains(where: { $0.id == Brand.salesforce.id || $0.name == Brand.salesforce.name }) {
          Button { addSalesforce() } label: { row("cloud.fill", "Salesforce", "Ready to use. Colors from its published design system") }
        }
      } header: { SwiftUI.Text(model.settings.brands.isEmpty ? "Start with one" : "Add another") }
      if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Brand kits").navigationBarTitleDisplayMode(.inline)
    .toolbar { if model.settings.brands.count > 1 { EditButton() } }
  }

  private var hasWork: Bool { model.settings.brands.contains(where: \.isWork) }
  private var example: String { model.settings.brands.first?.name ?? "" }

  private func addSalesforce() {
    problem = nil
    var b = Brand.salesforce
    b.isWork = !hasWork
    do { try model.saveBrand(b) } catch { problem = (error as? CodeModeError)?.description ?? error.localizedDescription }
  }
}

/// A kit as the cover of the deck it makes.
private struct BrandCard: View {
  let brand: Brand
  var logo: UIImage?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if let logo { SwiftUI.Image(uiImage: logo).resizable().scaledToFit().frame(height: 24) }
      HStack {
        SwiftUI.Text(brand.name.isEmpty ? "Your next deck" : brand.name).font(.title3.bold()).foregroundStyle(.white).lineLimit(1)
        Spacer()
        if brand.isWork {
          SwiftUI.Text("Work").font(.caption.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 9).padding(.vertical, 4).background(.white.opacity(0.18), in: Capsule())
        }
      }
      Capsule().fill(Color(hex: brand.accent)).frame(width: 48, height: 6)
    }
    .frame(maxWidth: .infinity, alignment: .leading).padding(18)
    .background(Color(hex: brand.dark), in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    .accessibilityElement(children: .combine)
  }
}

@MainActor private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
  HStack(spacing: 12) {
    SwiftUI.Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 28)
    VStack(alignment: .leading, spacing: 2) {
      SwiftUI.Text(title).font(.body.weight(.semibold)).foregroundStyle(.white)
      SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
    }
  }
}

/// One kit: name, colors, and the files that make it exact.
struct BrandKitView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State var brand: Brand
  @State var isNew = false
  @State private var logo: UIImage?
  @State private var hasTemplate = false
  @State private var adding: Adding?
  @State private var picking = false
  @State private var removing = false
  @State private var problem: String?
  private enum Adding { case logo, template }

  var body: some View {
    Form {
      Section {
        BrandCard(brand: brand, logo: logo).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
      }
      Section {
        TextField("Name, the way you'd say it", text: $brand.name).autocorrectionDisabled()
        ColorPicker("Main color", selection: color(\.accent), supportsOpacity: false)
        ColorPicker("Dark color, for covers", selection: color(\.dark), supportsOpacity: false)
        Toggle("This is what I mean by “work”", isOn: $brand.isWork).tint(Theme.accent)
        Button(isNew ? "Add kit" : "Save") { save() }.disabled(!changed)
      } header: { SwiftUI.Text("Name and colors") }
      if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      if !isNew {
        Section {
          Button { pick(.template) } label: { row("rectangle.on.rectangle.angled", "PowerPoint template", hasTemplate ? "Added. Decks are built from it" : "Best results. Add the official one") }
          if hasTemplate { Button("Remove template", role: .destructive) { attempt { try model.setTemplate(nil, of: brand.id) } } }
          Button { pick(.logo) } label: { row("seal", "Logo", logo != nil ? "Added" : brand.logoPackage != nil ? "Using the symbol \(brand.name) publishes" : "A PNG with a clear background is best") }
          if logo != nil { Button("Remove logo", role: .destructive) { attempt { try model.setBrandFile(.logo, nil, of: brand.id) } } }
        } header: { SwiftUI.Text("Official files") } footer: {
          SwiftUI.Text("Kept on this iPhone, and added to your own Anthropic account when an agent makes something with this kit. Other jobs never get them, and removing them here removes them there. Check that their owner is fine with that. Cowork on your Mac doesn't get these files, so add them there too.")
        }
        Button("Remove this kit", role: .destructive) { removing = true }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle(isNew ? "New kit" : "Brand kit").navigationBarTitleDisplayMode(.inline)
    .onAppear { load() }
    .fileImporter(isPresented: $picking, allowedContentTypes: adding == .logo ? [.png, .jpeg] : ["pptx", "potx"].compactMap { UTType(filenameExtension: $0) }) { result in
      attempt { try add(result.get()) }
    }
    .confirmationDialog("Remove \(brand.name)?", isPresented: $removing, titleVisibility: .visible) {
      Button("Remove", role: .destructive) { attempt { try model.removeBrand(brand.id); dismiss() } }
    } message: { SwiftUI.Text("Its colors, logo and template go too. Files you've already made stay as they are.") }
  }

  private var changed: Bool {
    !brand.name.trimmingCharacters(in: .whitespaces).isEmpty && (isNew || model.settings.brands.first { $0.id == brand.id } != brand)
  }

  private func color(_ which: WritableKeyPath<Brand, String>) -> Binding<Color> {
    Binding { Color(hex: brand[keyPath: which]) } set: { if let c = $0.rgb { brand[keyPath: which] = c.hex } }
  }

  private func pick(_ what: Adding) { adding = what; picking = true }

  private func attempt(_ work: () throws -> Void) {
    problem = nil
    do { try work() } catch { problem = (error as? CodeModeError)?.description ?? error.localizedDescription }
    load()
  }

  private func load() {
    logo = AppModel.brandFile(.logo, of: brand.id).flatMap(UIImage.init(data:))
    hasTemplate = AppModel.hasBrandFile(.pptx, of: brand.id) || AppModel.hasBrandFile(.potx, of: brand.id)
  }

  private func add(_ url: URL) throws {
    let allowed = url.startAccessingSecurityScopedResource()
    defer { if allowed { url.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: url)
    guard adding == .logo else { return try model.setTemplate(data, isPotx: url.pathExtension.lowercased() == "potx", of: brand.id) }
    guard let image = UIImage(data: data) else { throw CodeModeError("That picture couldn't be read.") }
    let scale = min(1, 1600 / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    try model.setBrandFile(.logo, UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }, of: brand.id)
  }

  private func save() {
    if let d = Color(hex: brand.dark).rgb, 0.2126 * d.r + 0.7152 * d.g + 0.0722 * d.b >= 0.35 {
      problem = "Pick a darker color for covers, so white titles stand out."
      return
    }
    attempt {
      brand.name = brand.name.trimmingCharacters(in: .whitespaces)
      // Only the preset knows its company's other colors and logo.
      if let was = model.settings.brands.first(where: { $0.id == brand.id }), was.name != brand.name { brand.more = [:]; brand.logoPackage = nil }
      try model.saveBrand(brand)
      isNew = false
    }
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
