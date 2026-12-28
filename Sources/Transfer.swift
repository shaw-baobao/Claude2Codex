import SwiftUI

struct TransferResult {
  let summary: Summary
  let folder: URL?
  let resolved: Set<String>
  let failure: String?
  let stopped: Bool
  static func run(
    _ plan: Review, home: URL, text: L10n, progress: @escaping @Sendable (Int) -> Void
  ) -> TransferResult {
    var batch: Batch?
    var failure: String?
    do {
      let bridge = try Bridge(home: home)
      batch = try Batch(home: home)
      try batch?.run(plan.chats, bridge, shouldStop: { Task.isCancelled }, progress: progress)
    } catch {
      failure = text.error(error)
    }
    let records = batch?.records ?? []
    let resolved = records.filter { $0.status == "verified" || $0.status == "skipped" }
    return TransferResult(
      summary: Summary(records, requested: plan.chats.count), folder: batch?.folder,
      resolved: Set(resolved.map(\.path)), failure: failure,
      stopped: Task.isCancelled && records.count < plan.chats.count)
  }
}

struct TransferSheet: View {
  let plan: Review
  let text: L10n
  let home: URL
  let finish: (Set<String>) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var job: Task<TransferResult, Never>?
  @State private var processed = 0
  @State private var result: TransferResult?
  @State private var stopping = false
  @State private var openError = false
  private func start() {
    guard job == nil, !plan.insufficient else { return }
    let data = plan
    let target = home
    let strings = text
    let update: @Sendable (Int) -> Void = { value in
      Task { @MainActor in processed = value }
    }
    let task = Task.detached(priority: .userInitiated) {
      TransferResult.run(data, home: target, text: strings, progress: update)
    }
    job = task
    Task { @MainActor in
      let outcome = await task.value
      result = outcome
      finish(outcome.resolved)
      job = nil
    }
  }
  var body: some View {
    VStack(spacing: 16) {
      if let result { complete(result) } else if job != nil { running } else { confirmation }
    }.padding(26).frame(width: 540)
      .interactiveDismissDisabled(job != nil || result != nil)
      .alert(text("open.error"), isPresented: $openError) { Button(text("ok")) {} }
  }

  @ViewBuilder var confirmation: some View {
    TransferMark(size: 52)
    VStack(spacing: 5) {
      Text(text("review")).font(.title2.bold())
      Text(text("review.summary", text.count(plan.chats.count), text.size(plan.bytes)))
        .foregroundStyle(.secondary)
    }
    VStack(spacing: 0) {
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(plan.sections) { section in
            HStack(spacing: 8) {
              Image(systemName: section.id == .temporary ? "ellipsis.bubble" : "folder")
                .foregroundStyle(.tint)
              Text(text.project(section.id)).lineLimit(1).help(text.detail(section.id))
              Spacer()
              Text(text.count(section.chats.count)).foregroundStyle(.secondary)
              Text(text.size(section.chats.bytes)).monospacedDigit().frame(
                width: 85, alignment: .trailing)
            }.frame(height: 32)
          }
        }
      }.frame(height: CGFloat(min(plan.sections.count, 4)) * 32)
      Divider().padding(.vertical, 6)
      if let free = plan.free {
        LabeledContent(text("available"), value: text.size(free))
      }
      if plan.chats.tasks > 0 {
        LabeledContent(text("tasks"), value: text.number(plan.chats.tasks))
      }
    }.padding(14).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    VStack(alignment: .leading, spacing: 8) {
      if plan.insufficient {
        Label(text("storage.low"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(
          .red)
      }
      if plan.hidden > 0 {
        Label(text("hidden", text.number(plan.hidden)), systemImage: "eye.slash")
      }
      Label(text("backup.notice"), systemImage: "externaldrive.badge.checkmark")
      Label(text("review.note"), systemImage: "info.circle")
    }.font(.callout).foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    HStack {
      Button(text("back")) { dismiss() }.keyboardShortcut(.cancelAction)
      Spacer()
      Button(text("start")) { start() }.buttonStyle(.borderedProminent)
        .disabled(plan.insufficient)
    }.controlSize(.large)
  }
  @ViewBuilder var running: some View {
    TransferMark(size: 58).padding(.top, 16)
    Text(text(stopping ? "stopping" : "transferring")).font(.title2.bold())
    ProgressView(value: Double(processed), total: Double(plan.chats.count)).progressViewStyle(
      .linear)
    Text(text("processed", text.number(processed), text.number(plan.chats.count))).monospacedDigit()
    Text(text("stop.note")).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(
      .center)
    Button(text("stop")) {
      stopping = true
      job?.cancel()
    }.disabled(stopping).controlSize(.large)
  }
  @ViewBuilder func complete(_ outcome: TransferResult) -> some View {
    let report = outcome.summary
    let warning = report.uncertain > 0 || outcome.failure != nil
    Image(
      systemName: warning
        ? "exclamationmark.triangle.fill"
        : outcome.stopped ? "pause.circle.fill" : "checkmark.circle.fill"
    )
    .font(.system(size: 48)).foregroundStyle(
      warning || outcome.stopped ? Color.orange : Color.green)
    Text(text(outcome.stopped ? "stopped" : warning ? "attention" : "finished")).font(
      .title2.bold())
    VStack(spacing: 10) {
      LabeledContent(text("verified"), value: text.number(report.verified))
      LabeledContent(text("skipped"), value: text.number(report.skipped))
      LabeledContent(text("uncertain"), value: text.number(report.uncertain))
      if report.remaining > 0 {
        LabeledContent(text("remaining"), value: text.number(report.remaining))
      }
    }.padding(16).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    if let error = outcome.failure {
      Text(error).textSelection(.enabled).foregroundStyle(.secondary)
    }
    if report.verified > 0 { Text(text("open.note")).foregroundStyle(.secondary) }
    if report.skipped > 0 { Text(text("skipped.note")).foregroundStyle(.secondary) }
    if report.uncertain > 0 { Text(text("attention.note")).foregroundStyle(.secondary) }
    HStack {
      if let url = outcome.folder {
        Button(text("backup")) { if !NSWorkspace.shared.open(url) { openError = true } }
      }
      Spacer()
      if report.verified > 0 {
        Button(text("open.codex")) {
          guard let target = Bridge.desktopURL else {
            openError = true
            return
          }
          NSWorkspace.shared.openApplication(at: target, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { openError = true } }
          }
        }
      }
      Button(text("done")) { dismiss() }.keyboardShortcut(.defaultAction)
    }.controlSize(.large)
  }
}
