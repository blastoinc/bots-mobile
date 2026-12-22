#if canImport(AppIntents)
import AppIntents
import Foundation

@available(iOS 16.0, *)
@MainActor private func response(_ command: String) async -> IntentDialog {
  let text: String = await withCheckedContinuation { continuation in
    BlastoVoice.shared.invoke("command", source: "siri", command: command) { result in
      let es = Locale.preferredLanguages.first?.hasPrefix("es") == true
      continuation.resume(returning: result as? String ??
        (es ? "Abre Blasto Bots." : "Open Blasto Bots."))
    }
  }
  return "\(text)"
}

@available(iOS 16.0, *)
struct BlastoShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: AskBotIntent(), phrases: ["Ask \(.applicationName)"],
                shortTitle: "Ask Blasto Bots", systemImageName: "mic")
    AppShortcut(intent: StatusBotIntent(), phrases: ["Read \(.applicationName) status"],
                shortTitle: "Read Blasto Bots status", systemImageName: "list.bullet")
    AppShortcut(intent: ApprovalsBotIntent(), phrases: ["Check \(.applicationName) approvals"],
                shortTitle: "Check Blasto Bots approvals", systemImageName: "checkmark.circle")
    AppShortcut(intent: PauseBotIntent(), phrases: ["Pause my bot in \(.applicationName)"],
                shortTitle: "Pause my bot in Blasto Bots", systemImageName: "pause")
    AppShortcut(intent: ResumeBotIntent(), phrases: ["Resume my bot in \(.applicationName)"],
                shortTitle: "Resume my bot in Blasto Bots", systemImageName: "play")
  }
}

@available(iOS 16.0, *)
struct AskBotIntent: AppIntent {
  static var title: LocalizedStringResource = "Ask Blasto Bots"
  static var openAppWhenRun: Bool = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let dialog = await response("ask")
    return .result(dialog: dialog)
  }
}

@available(iOS 16.0, *)
struct StatusBotIntent: AppIntent {
  static var title: LocalizedStringResource = "Read Blasto Bots status"
  static var openAppWhenRun: Bool = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let dialog = await response("status")
    return .result(dialog: dialog)
  }
}

@available(iOS 16.0, *)
struct ApprovalsBotIntent: AppIntent {
  static var title: LocalizedStringResource = "Check Blasto Bots approvals"
  static var openAppWhenRun: Bool = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let dialog = await response("approvals")
    return .result(dialog: dialog)
  }
}

@available(iOS 16.0, *)
struct PauseBotIntent: AppIntent {
  static var title: LocalizedStringResource = "Pause my bot in Blasto Bots"
  static var openAppWhenRun: Bool = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let dialog = await response("pause")
    return .result(dialog: dialog)
  }
}

@available(iOS 16.0, *)
struct ResumeBotIntent: AppIntent {
  static var title: LocalizedStringResource = "Resume my bot in Blasto Bots"
  static var openAppWhenRun: Bool = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let dialog = await response("resume")
    return .result(dialog: dialog)
  }
}
#endif
