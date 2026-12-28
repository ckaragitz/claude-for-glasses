import ClaudeKit
import SwiftUI

/// Where each kind of work goes: Local or Remote.
struct PlacesView: View {
  @Environment(AppModel.self) private var model
  @State private var timing = false
  @State private var problem: String?

  private var both: Bool { model.hasKey && !model.computers.isEmpty }

  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        Picker("Everything", selection: Binding(get: { model.placeForAll }, set: { model.settings.places.all = $0 })) {
          SwiftUI.Text("My defaults").tag(Place?.none)
          SwiftUI.Text("Local").tag(Place?.some(.local))
          SwiftUI.Text("Remote").tag(Place?.some(.remote))
        }
        .pickerStyle(.segmented).disabled(!both)
        if model.computers.isEmpty { NavigationLink("Connect your Mac for Local") { MacSetupView() } }
        if !model.hasKey { NavigationLink("Add an API key for Remote") { KeySetupView() } }
      } footer: {
        SwiftUI.Text(note)
      }

      Section {
        ForEach(Work.allCases, id: \.self) { row($0) }
        LabeledContent("Code", value: model.codeReady ? "On \(model.codeLabel)" : "Not set up")
        LabeledContent("Agents", value: model.hasKey ? "Remote" : "Needs Remote")
      } header: {
        SwiftUI.Text("My defaults")
      } footer: {
        SwiftUI.Text("If the place you picked can't answer, the other one does. Code runs where you set it up, and your own agents only run in your Anthropic account.")
      }
      if !model.settings.places.chosen.isEmpty {
        Button("Go back to the usual defaults") { model.settings.places.chosen = [:] }
      }

      Section {
        Button {
          timing = true
          problem = nil
          Task {
            problem = await model.timeBoth()
            timing = false
          }
        } label: {
          HStack {
            Label(timing ? "Timing both, about two minutes" : "Time Local and Remote", systemImage: "stopwatch")
            if timing { Spacer(); ProgressView() }
          }
        }
        .disabled(timing || !both)
        if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      } footer: {
        SwiftUI.Text("Asks a few short questions in both places: plain ones, ones that need the web, and ones with a photo. Each kind then defaults to the quicker place. It costs a few cents.")
      }
    }
    .scrollContentBackground(.hidden)
    .background(Theme.background)
    .navigationTitle("Local or Remote")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ w: Work) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Picker(w.name, selection: Binding(get: { model.order(for: w).first ?? .local }, set: { model.settings.places.choose($0, for: w) })) {
        ForEach(Place.allCases, id: \.self) { SwiftUI.Text($0 == model.settings.places.usual(w) ? "\($0.name) (default)" : $0.name).tag($0) }
      }
      .disabled(!both || model.settings.places.all != nil)
      if let t = model.settings.places.timed[w], let local = t[.local], let remote = t[.remote] {
        SwiftUI.Text(String(format: "First words: Local %.1f s, Remote %.1f s", local, remote)).font(.caption).foregroundStyle(Theme.secondary)
      }
    }
  }

  private var note: String {
    let local = "Local is your Mac, on your Claude plan.", remote = "Remote is Claude's API, with your key. It works while your Mac is asleep, and costs credits."
    return switch model.placeForAll {
    case nil: "\(local) \(remote)"
    case .local: model.hasKey ? "\(local) While your Mac is asleep, Claude says it isn't connected." : local
    case .remote: remote
    }
  }
}

extension AppModel {
  /// Times Chat and Look in both places from this phone, so the defaults come from what it's like here. Says what went wrong, if anything did.
  func timeBoth() async -> String? {
    guard let key = KeyStore.load(), !computers.isEmpty else { return "Set up both Local and Remote first." }
    if let over = overToday { return over }
    let local = MacChat(computers: computers, key: nil, web: settings.chatWebSearch)
    let remote = ChatEngine(config: ClaudeConfig(apiKey: key, webSearch: settings.chatWebSearch, city: settings.situation.here))
    let questions = ["What's a good stretch for a stiff neck?", "How long do I boil an egg?", "What's the difference between a crow and a raven?"]
    let picture = Self.jpeg(Self.busyPicture())
    let web = ["What's the weather in Paris right now?", "What's the top news story today?", "What's the price of gold right now?"]
    for (w, asked, photo) in [(Work.chat, questions, nil as Data?), (.web, settings.chatWebSearch ? web : [], nil), (.look, ["What's in this picture?", "Which color stands out here?", "Is there any writing in this?"], picture)] where !asked.isEmpty {
      let a = await firstWords(local, asking: asked, photo: photo), b = await firstWords(remote, asking: asked, photo: photo)
      spent(a.cost + b.cost)
      guard let l = a.seconds else { return "Your Mac didn't answer. Is it awake?" }
      guard let r = b.seconds else { return "Claude's API didn't answer. Check your key and your signal." }
      glasses.log.notice("Timed \(w.rawValue, privacy: .public). Local: \(l, format: .fixed(precision: 2)) s, Remote: \(r, format: .fixed(precision: 2)) s")
      settings.places.timed[w] = [.local: l, .remote: r]
    }
    return nil
  }

  /// About as big to send as a real photo from the glasses.
  private static func busyPicture() -> UIImage {
    let size = CGSize(width: 960, height: 1280)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { c in
      for _ in 0..<6000 {
        UIColor(hue: .random(in: 0...1), saturation: 0.5, brightness: .random(in: 0.3...1), alpha: 1).setFill()
        c.cgContext.fillEllipse(in: CGRect(x: .random(in: 0...size.width), y: .random(in: 0...size.height), width: .random(in: 6...40), height: .random(in: 6...40)))
      }
    }
  }
}
