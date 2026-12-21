import SwiftUI

@main
struct ClaudeGlassesApp: App {
  @State private var model = AppModel()
  @AppStorage("onboarded") private var onboarded = false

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
    }
  }
}

struct OnboardingView: View {
  @Environment(AppModel.self) private var model
  var finish: () -> Void
  @State private var page = 0
  @State private var key = ""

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
          if !key.isEmpty { model.saveKey(key) }
          finish()
        }
      } label: {
        SwiftUI.Text(page < 2 ? "Continue" : (key.isEmpty ? "Try the demo" : "Start"))
          .font(.headline).foregroundStyle(.black)
          .frame(maxWidth: .infinity).padding(.vertical, 16)
          .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
      .padding(24)
    }
    .background(Theme.background.ignoresSafeArea())
  }

  private var welcome: some View {
    VStack(spacing: 22) {
      Spacer()
      ClawdView(mood: .happy, size: 120)
      SwiftUI.Text("Claude, on your glasses").font(Theme.title(32)).multilineTextAlignment(.center)
      SwiftUI.Text("Ask anything by voice. Watch Claude think, search and answer right in your view. Send agents off to do real work and approve their steps with a pinch.")
        .multilineTextAlignment(.center).foregroundStyle(Theme.secondary)
      Spacer()
    }
    .padding(.horizontal, 28)
  }

  private var privacy: some View {
    VStack(alignment: .leading, spacing: 20) {
      Spacer()
      StarburstView(active: true, size: 56).frame(maxWidth: .infinity)
      SwiftUI.Text("Private by design").font(Theme.title(30)).frame(maxWidth: .infinity)
      PrivacyRow(icon: "lock.shield", title: "Your key, your data",
                 detail: "Questions go straight from your iPhone to Anthropic. There's no server in between.")
      PrivacyRow(icon: "eye.slash", title: "Camera off by default",
                 detail: "Look is optional, and even then takes one photo only when you press it.")
      PrivacyRow(icon: "chart.bar.xaxis", title: "No toolkit analytics",
                 detail: "Meta's toolkit analytics and crash reports are switched off in this app.")
      Spacer()
    }
    .padding(.horizontal, 28)
  }

  private var connect: some View {
    VStack(alignment: .leading, spacing: 18) {
      Spacer()
      SwiftUI.Text("Two quick steps").font(Theme.title(30))
      VStack(alignment: .leading, spacing: 8) {
        SwiftUI.Text("1. Connect your glasses").font(.headline)
        SwiftUI.Text("Opens the Meta AI app to allow Claude to use the display.").font(.footnote).foregroundStyle(Theme.secondary)
        Button("Connect glasses") { Task { await model.glasses.register() } }
          .buttonStyle(.bordered).tint(Theme.accent)
      }
      VStack(alignment: .leading, spacing: 8) {
        SwiftUI.Text("2. Add your Claude API key").font(.headline)
        SwiftUI.Text("From console.anthropic.com. Skip it to try the demo first.").font(.footnote).foregroundStyle(Theme.secondary)
        SecureField("sk-ant-…", text: $key)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
      }
      Spacer()
    }
    .padding(.horizontal, 28)
  }
}
