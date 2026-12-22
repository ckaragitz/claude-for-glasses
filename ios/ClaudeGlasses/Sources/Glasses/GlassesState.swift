import ClaudeKit
import UIKit

// Plain state shared by the glasses display and the phone UI.
// (No SwiftUI or Display DSL imports here, so both sides can use it.)

enum GlassesScreen: Equatable, Sendable {
  case home
  case listening
  case chat
  case agents
  case code
  case run(String)
  case approval(String)
}

/// What a spoken request is for.
enum ListenIntent: Equatable, Sendable {
  case ask
  case look
  case agentTask
  case followUp(runId: String)
  case codeTask
  case codePickup(sessionId: String)

  var prompt: String {
    switch self {
    case .ask: "Ask me anything"
    case .look: "What do you want to know?"
    case .agentTask: "What should the agent do?"
    case .followUp: "Tell the agent"
    case .codeTask: "What should Claude Code build or fix?"
    case .codePickup: "What should it look into?"
    }
  }
}

/// A button press, tap or swipe from the glasses or Neural Band.
enum GlassesInput: Sendable {
  case select, back, left, right, up, down, capture
}

struct RunSummary: Equatable, Sendable, Identifiable {
  var id: String
  var title: String
  var feed: Feed
  /// A Code mode run (the coding agent or your own Claude Code).
  var isCode = false
}

/// Code mode on the glasses: shown only once it's set up on the phone.
struct CodePanel: Equatable, Sendable {
  /// Which Code mode is wired up ("Coding agent", "Your Claude Code").
  var label: String
  /// Sessions you can pick up (from your own Claude Code).
  var pickUp: [CodeRow]
}

struct CodeRow: Equatable, Sendable, Identifiable {
  var id: String
  var title: String
  var detail: String
}

/// Everything a glasses screen needs to draw itself.
struct GlassesSnapshot: Sendable {
  var screen: GlassesScreen
  var listenIntent: ListenIntent
  var partialTranscript: String
  var prompt: String?
  var photo: UIImage?
  var chat: Feed
  var page: Int
  var runs: [RunSummary]
  var visionEnabled: Bool
  var demo: Bool
  /// Animation frame, advanced only while something is in progress.
  var tick: Int = 0
  /// Code mode, when it's set up.
  var code: CodePanel? = nil

  var agentRuns: [RunSummary] { runs.filter { !$0.isCode } }
  var codeRuns: [RunSummary] { runs.filter(\.isCode) }

  func run(_ id: String) -> RunSummary? { runs.first { $0.id == id } }
}

/// What the glasses can ask the app to do (from on-display buttons).
struct GlassesActions: Sendable {
  var listen: @Sendable @MainActor (ListenIntent) -> Void
  var look: @Sendable @MainActor () -> Void
  var show: @Sendable @MainActor (GlassesScreen) -> Void
  var decide: @Sendable @MainActor (_ runId: String, _ approvalId: String, _ allow: Bool) -> Void
  var stopRun: @Sendable @MainActor (String) -> Void
  var page: @Sendable @MainActor (Int) -> Void
}
