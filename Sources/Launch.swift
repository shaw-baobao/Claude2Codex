import SwiftUI

struct Launch: View {
  @AppStorage("interfaceLanguage") private var language: Language = .system
  @State private var ready = false
  @State private var update: Installation?
  @State private var issue: String?
  @State private var attempt = 0
  private var text: L10n { L10n(language) }

  var body: some View {
    if ready {
      Workspace().frame(minWidth: 820, minHeight: 560)
    } else {
      VStack(spacing: 18) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
        Text("Claude2Codex").font(.title.bold())
        if let issue {
          Text(text(issue)).multilineTextAlignment(.center)
          HStack {
            Button(text("install.here")) { ready = true }
            Button(text("retry")) { attempt += 1 }.keyboardShortcut(.defaultAction)
          }
        } else if let update {
          Text(
            text(
              "install.update", (update.destination.path as NSString).abbreviatingWithTildeInPath)
          )
          .multilineTextAlignment(.center)
          HStack {
            Button(text("install.here")) { ready = true }
            Button(text("install.confirm")) {
              self.update = nil
              Task { await launch(update, confirmedUpdate: true) }
            }.keyboardShortcut(.defaultAction)
          }
        } else {
          ProgressView(text("install.progress")).controlSize(.small)
        }
      }
      .frame(maxWidth: 450).padding(32)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .task(id: attempt) {
        issue = nil
        guard let plan = await Task.detached(operation: { Installation.pending() }).value else {
          ready = true
          return
        }
        if plan.action == .update {
          update = plan
        } else {
          await launch(plan, confirmedUpdate: false)
        }
      }
    }
  }

  @MainActor private func launch(_ plan: Installation, confirmedUpdate: Bool) async {
    let target = plan.destination.standardizedFileURL
    let running = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
    ).first { $0.bundleURL?.standardizedFileURL == target && $0 != .current }
    if running != nil && plan.action == .update {
      issue = "install.busy"
      return
    }
    do {
      try await Task.detached { try plan.install(confirmedUpdate: confirmedUpdate) }.value
      if let running {
        running.activate()
      } else {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let app = try await NSWorkspace.shared.openApplication(at: target, configuration: config)
        guard app != .current, app.bundleURL?.standardizedFileURL == target else {
          throw Problem("install.failed")
        }
      }
      NSApp.terminate(nil)
    } catch {
      issue = (error as? Problem)?.text ?? "install.failed"
    }
  }
}
