import SwiftUI
import UniformTypeIdentifiers

struct TransferResult {
  let summary: Summary
  let folder: URL?
  let resolved: Set<String>
  let failure: String?
  let stopped: Bool
  static func run(
    _ plan: Review, projects: ProjectPlan, home: URL, text: L10n,
    progress: @escaping @Sendable (Int) -> Void
  ) -> TransferResult {
    var batch: Batch?
    var failure: String?
    do {
      let bridge = try Bridge(home: home)
      batch = try Batch(home: home)
      try batch?.run(
        plan.chats, bridge, plan: projects, shouldStop: { Task.isCancelled }, progress: progress)
    } catch {
      failure = text.error(error)
    }
    let records = batch?.records ?? []
    let resolved = records.filter {
      $0.status == "verified" || $0.status == "skipped" || $0.needsProject
    }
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
  @State private var projects: ProjectPlan?
  @State private var projectError: String?
  @State private var reload = 0
  @State private var choosing: Project?
  @State private var showFolderPicker = false
  @State private var invalidFolder = false

  private func previewProjects() async {
    projectError = nil
    let sources = plan.chats
    let home = home
    do {
      let preview = try await Task.detached(priority: .userInitiated) {
        try ProjectPlan.load(sources, home: home)
      }.value
      if !Task.isCancelled { projects = preview }
    } catch {
      if !Task.isCancelled { projectError = text.error(error) }
    }
  }

  private func start() {
    guard job == nil, !plan.insufficient, let projects, projects.ready else { return }
    let data = plan
    let target = home
    let strings = text
    let update: @Sendable (Int) -> Void = { value in
      Task { @MainActor in processed = value }
    }
    let task = Task.detached(priority: .userInitiated) {
      TransferResult.run(data, projects: projects, home: target, text: strings, progress: update)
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
    }.padding(26).frame(width: 568)
      .task(id: reload) { await previewProjects() }
      .interactiveDismissDisabled(job != nil || result != nil)
      .alert(text("open.error"), isPresented: $openError) { Button(text("ok")) {} }
      .alert(text("folder.invalid"), isPresented: $invalidFolder) { Button(text("ok")) {} }
      .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
        guard let source = choosing, let folder = try? result.get() else { return }
        let path = folder.standardizedFileURL.path
        guard path != "/", !ProjectPlan.unavailable(path), Project(cwd: path).root == path else {
          invalidFolder = true
          return
        }
        projects?.replace(source, with: .folder(path))
      }
  }

  private func recoveryMenu(_ source: Project, count: Int, active: Bool) -> some View {
    Menu {
      if let root = source.root {
        if !ProjectPlan.unavailable(root) {
          Button(text("folder.parent")) { projects?.replace(source, with: .folder(root)) }
        } else {
          Button(text("folder.choose")) {
            choosing = source
            showFolderPicker = true
          }
        }
      } else {
        Button(text("folder.temporary")) {
          projects?.replace(source, with: .separateWorkspaces)
        }
      }
      if active {
        Divider()
        Button(text("folder.reset")) { projects?.replace(source, with: nil) }
      }
    } label: {
      Text(text(active ? "folder.replaced" : "folder.missing", text.number(count)))
        .foregroundStyle(active ? Color.accentColor : .orange)
    }.fixedSize().controlSize(.small)
  }

  @ViewBuilder private func destinationRow(_ section: ProjectSection, _ preview: ProjectPlan)
    -> some View
  {
    let root = preview.root(for: section.id)
    let destination = root.flatMap { preview.selected[$0] }
    let choices = root.flatMap { preview.choices[$0] } ?? []
    let missing = section.chats.filter { preview.missing.contains($0.cwd) }.count
    let replaced = preview.replacements[section.id] != nil
    let detail =
      replaced
      ? (root.map { text.detail(.folder($0)) } ?? text("folder.separate")) : text.detail(section.id)
    HStack(spacing: 10) {
      Image(
        systemName: missing > 0 && !replaced
          ? "folder.badge.questionmark" : root == nil ? "ellipsis.bubble" : "folder"
      )
      .foregroundStyle(missing > 0 && !replaced ? Color.orange : Color.accentColor)
      .frame(width: 20)
      VStack(alignment: .leading, spacing: 2) {
        Text(destination?.name ?? text.project(section.id)).fontWeight(.medium).lineLimit(1)
        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }.help(detail)
      Spacer(minLength: 0)
      if missing > 0 {
        recoveryMenu(section.id, count: missing, active: replaced)
      }
      if let root, choices.count > 1 {
        Menu(text(destination == nil ? "project.choose" : "project.change")) {
          ForEach(choices, id: \.id) { option in
            Button {
              projects?.choose(option, for: root)
            } label: {
              let primary = (option.roots.first ?? root) as NSString
              let label = "\(option.name) · \(primary.abbreviatingWithTildeInPath)"
              if destination?.id == option.id {
                Label(label, systemImage: "checkmark")
              } else {
                Text(label)
              }
            }
          }
        }.fixedSize()
      } else if missing < section.chats.count || replaced {
        let creating = root != nil && destination?.id == nil
        Text(text(root == nil ? "project.none" : creating ? "project.new" : "project.existing"))
          .font(.callout).foregroundStyle(creating ? Color.accentColor : .secondary).fixedSize()
      }
      VStack(alignment: .trailing, spacing: 2) {
        Text(text.count(section.chats.count))
        Text(text.size(section.chats.bytes)).font(.caption).foregroundStyle(.secondary)
      }.monospacedDigit().fixedSize().frame(
        minWidth: text.language == .english ? 116 : 74, alignment: .trailing)
    }.frame(height: 46).accessibilityElement(children: .contain)
  }

  private func metric(_ key: String, _ value: String) -> some View {
    HStack {
      Text(text(key)).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }.accessibilityElement(children: .combine)
  }

  @ViewBuilder var confirmation: some View {
    TransferMark(size: 52)
    VStack(spacing: 5) {
      Text(text("review")).font(.title2.bold())
      Text(text("review.summary", text.count(plan.chats.count), text.size(plan.bytes)))
        .foregroundStyle(.secondary)
    }
    VStack(spacing: 0) {
      if let projects {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(plan.sections) { section in destinationRow(section, projects) }
          }
        }.frame(height: CGFloat(min(plan.sections.count, 4)) * 46)
      } else if let projectError {
        HStack {
          Label(projectError, systemImage: "exclamationmark.triangle").fixedSize(
            horizontal: false, vertical: true)
          Spacer()
          Button(text("retry")) { reload += 1 }
        }.padding(.vertical, 8)
      } else {
        ProgressView(text("project.checking")).controlSize(.small).padding(.vertical, 8)
      }
      Divider().padding(.vertical, 8)
      if let free = plan.free {
        metric("available", text.size(free))
      }
      if plan.chats.tasks > 0 {
        metric("tasks", text.number(plan.chats.tasks)).padding(.top, 5)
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
      if let projects, !projects.missing.isEmpty {
        if projects.missingCount > 0 {
          Label(
            text("project.offline", text.number(projects.missingCount)),
            systemImage: "folder.badge.questionmark")
        }
        if !projects.replacements.isEmpty {
          Label(text("folder.copy"), systemImage: "folder.badge.gearshape")
        }
      }
      Label(text("backup.notice"), systemImage: "externaldrive.badge.checkmark")
      if projects?.replacements.isEmpty != false {
        Label(text("review.note"), systemImage: "info.circle")
      }
    }.font(.callout).foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    HStack {
      Button(text("back")) { dismiss() }.keyboardShortcut(.cancelAction)
      Spacer()
      Button(text("start")) { start() }.buttonStyle(.borderedProminent)
        .disabled(plan.insufficient || projects?.ready != true)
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
      metric("verified", text.number(report.verified))
      metric("skipped", text.number(report.skipped))
      metric("uncertain", text.number(report.uncertain))
      if report.remaining > 0 {
        metric("remaining", text.number(report.remaining))
      }
    }.padding(16).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    if let error = outcome.failure {
      Text(error).textSelection(.enabled).foregroundStyle(.secondary)
    }
    if report.verified > 0 { Text(text("open.note")).foregroundStyle(.secondary) }
    if report.skipped > 0 { Text(text("skipped.note")).foregroundStyle(.secondary) }
    if report.pendingProjects > 0 {
      Text(text("project.pending", text.number(report.pendingProjects))).foregroundStyle(.secondary)
    }
    if report.missingFolder > 0 {
      Text(text("project.restore", text.number(report.missingFolder))).foregroundStyle(.secondary)
    }
    if report.uncertain > report.pendingProjects + report.missingFolder {
      Text(text("attention.note")).foregroundStyle(.secondary)
    }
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
