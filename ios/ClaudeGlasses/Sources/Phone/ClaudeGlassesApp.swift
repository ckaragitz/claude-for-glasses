import ClaudeKit
import SwiftUI

@main
struct ClaudeGlassesApp: App {
  @State private var model = AppModel.shared
  @AppStorage("onboarded") private var onboarded = false
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      Group {
        if onboarded {
          HomeView()
        } else {
          OnboardingView { onboarded = true }
        }
      }
      .environment(model)
      .preferredColorScheme(.dark)
      .tint(Theme.accent)
      .onOpenURL { model.handleURL($0) }
      .onChange(of: phase, initial: true) { _, now in
        Retry.looking = now == .active
        if now == .active { model.becameActive() } else if now == .background { model.leftFront() }
      }
    }
  }
}

struct OnboardingView: View {
  @Environment(AppModel.self) private var model
  var finish: () -> Void
  @State private var page = 0
  @State private var key = ""
  @State private var appeared = false
  @State private var voiceOn = false
  @State private var voiceRefused = false
  @State private var checking = false
  @State private var problem: String?

  var body: some View {
    VStack(spacing: 0) {
      TabView(selection: $page) {
        welcome.tag(0)
        privacy.tag(1)
        connect.tag(2)
      }
      .tabViewStyle(.page(indexDisplayMode: .always))

      Button {
        if page < 2 { withAnimation { page += 1 } } else {
          guard !key.isEmpty, !model.hasKey else {
            // Made-up answers never go on real glasses.
            if demoOnly { model.settings.simulatedGlasses = true }
            return finish()
          }
          checking = true
          Task {
            problem = await model.saveKey(key)
            checking = false
            // Saved but with a warning, like no credit: let them read it. The next tap goes on.
            if problem == nil { finish() }
          }
        }
      } label: {
        SwiftUI.Text(page < 2 ? "Continue" : (checking ? "Checking your key…" : !key.isEmpty && !model.hasKey ? "Check key and start" : demoOnly ? "Try the demo" : model.isSetUp ? "Start" : "Set up later"))
          // Without a key, the demo is there, but it isn't the way forward.
          .font(.headline).foregroundStyle(demoOnly ? Color.white : .black)
          .frame(maxWidth: .infinity).padding(.vertical, 16)
          .background(demoOnly ? Theme.raised : Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
      .disabled(checking)
      .padding(24)
    }
    .background(Theme.background)
    .sheet(item: Binding(get: { model.pairing }, set: { model.pairing = $0 })) { PairingSheet(link: $0) }
    .onAppear {
      withAnimation(.spring(duration: 1.1, bounce: 0.35).delay(0.1)) { appeared = true }
    }
  }

  private var demoOnly: Bool { page == 2 && key.isEmpty && !model.isSetUp && !glassesReady }

  private var welcome: some View {
    VStack(spacing: 22) {
      Spacer()
      ZStack {
        StarburstView(active: true, size: 96)
          .scaleEffect(appeared ? 1 : 0.6)
          .opacity(appeared ? 1 : 0)
          .offset(y: -36)
        ClawdView(mood: .happy, size: 70)
          .offset(y: appeared ? 78 : 120)
          .opacity(appeared ? 1 : 0)
          .animation(.spring(duration: 0.9, bounce: 0.45).delay(0.55), value: appeared)
      }
      .frame(height: 280)
      SwiftUI.Text("Claude, on your glasses")
        .font(Theme.title(34)).multilineTextAlignment(.center)
        .opacity(appeared ? 1 : 0).offset(y: appeared ? 0 : 16)
        .animation(.easeOut(duration: 0.6).delay(0.75), value: appeared)
      SwiftUI.Text("Say “Claude” and ask, build, or think out loud. Answers land in your view, agents do the work, and your terminal can find you anywhere.")
        .multilineTextAlignment(.center).foregroundStyle(Theme.secondary)
        .opacity(appeared ? 1 : 0).offset(y: appeared ? 0 : 16)
        .animation(.easeOut(duration: 0.6).delay(0.95), value: appeared)
      Spacer()
    }
    .padding(.horizontal, 28)
  }

  private var privacy: some View {
    ScrollView { VStack(alignment: .leading, spacing: 20) {
      StarburstView(active: true, size: 56).frame(maxWidth: .infinity)
      SwiftUI.Text("Private by design").font(Theme.title(30)).frame(maxWidth: .infinity)
      PrivacyRow(icon: "lock.shield", title: "Your key, your data",
                 detail: "Questions go straight from your iPhone to Anthropic. There's no server in between.")
      PrivacyRow(icon: "eye.slash", title: "Camera off by default",
                 detail: "Look is optional, and even then takes one photo only when you ask.")
      PrivacyRow(icon: "chart.bar.xaxis", title: "No toolkit analytics",
                 detail: "Meta's toolkit analytics and crash reports are switched off in this app.")
    }
    .padding(.horizontal, 28).padding(.vertical, 60) }
    .scrollBounceBehavior(.basedOnSize)
  }

  private var glassesReady: Bool { [.waitingForGlasses, .connecting, .connected, .closed].contains(model.glassesStatus) }

  private var connect: some View {
    ScrollView { VStack(alignment: .leading, spacing: 26) {
      SwiftUI.Text("A few quick steps").font(Theme.title(30))
      VStack(alignment: .leading, spacing: 10) {
        step("1. Add your Claude API key", done: model.isSetUp)
        SwiftUI.Text(model.computers.isEmpty ? "It stays on this iPhone. To use your Claude plan instead, set up your Mac and scan its code with the iPhone's camera." : "Your Mac is connected, so Claude works on your plan. A key is optional.").font(.footnote).foregroundStyle(Theme.secondary)
        if !model.hasKey {
          SecureField("sk-ant-…", text: $key)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
          KeyHelp(key: $key)
        }
        if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      }
      VStack(alignment: .leading, spacing: 10) {
        step("2. Connect your glasses", done: glassesReady)
        SwiftUI.Text("Opens the Meta AI app to allow Claude to use the display.").font(.footnote).foregroundStyle(Theme.secondary)
        if case .failed(let why) = model.glassesStatus { SwiftUI.Text(why).font(.footnote).foregroundStyle(.orange) }
        if !glassesReady { Button("Connect glasses") { Task { await model.glasses.register() } }.buttonStyle(.bordered).tint(Theme.accent) }
      }
      VStack(alignment: .leading, spacing: 10) {
        step("3. Turn on voice and alerts", done: voiceOn)
        SwiftUI.Text("So “Claude, …” just works, and you hear about it when Claude needs you. Anything you don't say to Claude is thrown away on this phone.")
          .font(.footnote).foregroundStyle(Theme.secondary)
        if !voiceOn {
          Button("Turn on") {
            Task {
              model.notificationsOn = await model.notifier.requestPermission()
              voiceOn = await model.allowMicrophone()
              voiceRefused = !voiceOn
            }
          }
          .buttonStyle(.bordered).tint(Theme.accent)
        }
        if voiceRefused, !voiceOn { SwiftUI.Text(AskingToggle.microphone).font(.footnote).foregroundStyle(.orange) }
      }
      VStack(alignment: .leading, spacing: 10) {
        step("4. Let Claude see, if you like", done: model.settings.lookEnabled)
        SwiftUI.Text("Look takes one photo when you ask about what's in front of you. The camera is off otherwise.").font(.footnote).foregroundStyle(Theme.secondary)
        AskingToggle(title: "Look", icon: "eye", isOn: model.settings.lookEnabled, refused: AskingToggle.camera) { await model.setLook($0) }
      }
    }
    .padding(.horizontal, 28).padding(.vertical, 40) }
    .scrollDismissesKeyboard(.interactively)
  }

  private func step(_ title: String, done: Bool) -> some View {
    HStack(spacing: 8) {
      SwiftUI.Text(title).font(.headline)
      if done { SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green).transition(.scale) }
    }
    .animation(.spring(duration: 0.4), value: done)
  }
}
