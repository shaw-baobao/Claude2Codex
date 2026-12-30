import SwiftUI
import UniformTypeIdentifiers

struct TransferResult {
  let summary: Summary
  let folder: URL?
  let resolved: Set<String>
  let failure: String?
  let stopped: Bool
  enum SidebarStatus { case unchanged, saved, pending }
  let sidebar: SidebarStatus
  static func run(
    _ plan: Review, projects: ProjectPlan, home: URL, text: L10n,
    progress: @escaping @Sendable (Int) -> Void
  ) -> TransferResult {
    var batch: Batch?
    var failure: String?
    var sidebar = SidebarStatus.unchanged
    do {
      let bridge = try Bridge(home: home)
      batch = try Batch(home: home)
      try batch?.run(
        plan.chats, bridge, plan: projects, shouldStop: { Task.isCancelled }, progress: progress)
      if !Task.isCancelled, let batch,
        batch.records.contains(where: { $0.status == "verified" && $0.destination?.id != nil }),
        FileManager.default.fileExists(atPath: SidebarRepair.database(in: home).path)
      {
        // Bind exactly the conversations and projects confirmed by the transfer.
        // A settings conflict must never turn into a second conversation import.
        do {
          let repair = try SidebarRepair(batch: batch, api: bridge)
          let preview = try repair.prepare().preview
          if preview.count > 0 && !Task.isCancelled {
            let saved = try repair.prepare(confirming: preview)
            if saved.preview.count > 0 { sidebar = .saved }
          }
        } catch { sidebar = .pending }
      }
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
      stopped: Task.isCancelled && records.count < plan.chats.count, sidebar: sidebar)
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
  @State private var showingDetails = false
  @State private var editingProject: Project?

  private var singleProject: Bool { plan.sections.count == 1 }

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
    guard job == nil, editingProject == nil, !plan.insufficient, let projects, projects.ready else {
      return
    }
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
    }.padding(24).frame(width: singleProject ? 484 : 568)
      .task(id: reload) { await previewProjects() }
      .interactiveDismissDisabled(
        job != nil || result != nil || showingDetails || editingProject != nil
      )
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
          ? "folder.badge.questionmark" : root == nil ? "ellipsis.bubble.fill" : "folder.fill"
      )
      .font(.title3)
      .foregroundStyle(missing > 0 && !replaced ? Color.orange : Color.accentColor)
      .frame(width: 20).accessibilityHidden(true)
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
        if let destination, destination.id == nil {
          NewProjectButton(
            destination: destination, source: section.id, text: text, plan: $projects,
            editing: $editingProject)
        } else {
          Text(text(root == nil ? "project.none" : "project.existing"))
            .font(.callout).foregroundStyle(.secondary).fixedSize()
        }
      }
      if !singleProject {
        VStack(alignment: .trailing, spacing: 2) {
          Text(text.count(section.chats.count))
          Text(text.size(section.chats.bytes)).font(.caption).foregroundStyle(.secondary)
        }.monospacedDigit().fixedSize().frame(
          minWidth: text.language == .english ? 116 : 74, alignment: .trailing)
      }
    }.frame(height: 46).accessibilityElement(children: .contain)
  }

  private func metric(_ key: String, _ value: String) -> some View {
    HStack {
      Text(text(key)).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }.accessibilityElement(children: .combine)
  }

  @ViewBuilder private var destinations: some View {
    if let projects {
      if singleProject, let section = plan.sections.first {
        destinationRow(section, projects)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(plan.sections) { section in destinationRow(section, projects) }
          }
        }.frame(height: CGFloat(min(plan.sections.count, 4)) * 46)
      }
    } else if let projectError {
      HStack {
        Label(projectError, systemImage: "exclamationmark.triangle")
          .fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button(text("retry")) { reload += 1 }
      }
    } else {
      ProgressView(text("project.checking")).controlSize(.small)
    }
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(text("review.details")).font(.headline)
      metric("backup.local", text("backup.format"))
      if let free = plan.free { metric("available", text.size(free)) }
      Divider()
      Text(text("backup.notice"))
      if FileManager.default.fileExists(atPath: SidebarRepair.database(in: home).path) {
        Text(text("sidebar.note"))
      }
      Text(text(projects?.replacements.isEmpty == false ? "folder.copy" : "review.note"))
    }
    .font(.callout).fixedSize(horizontal: false, vertical: true)
    .frame(width: 286, alignment: .leading).padding(16)
  }

  @ViewBuilder private var warnings: some View {
    let missing = projects?.missingCount ?? 0
    if plan.insufficient || plan.hidden > 0 || missing > 0 {
      VStack(alignment: .leading, spacing: 6) {
        if plan.insufficient, let free = plan.free {
          Label(text("storage.low", text.size(free)), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
        if missing > 0 {
          Label(
            text("project.offline", text.number(missing)), systemImage: "folder.badge.questionmark")
        }
        if plan.hidden > 0 {
          Label(text("hidden", text.number(plan.hidden)), systemImage: "eye.slash")
        }
      }
      .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private var confirmation: some View {
    VStack(spacing: 6) {
      TransferMark(size: 52).padding(.bottom, 4)
      Text(text("review")).font(.title2.bold())
      Text(text.reviewSummary(plan))
        .foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    destinations
      .frame(maxWidth: .infinity, minHeight: 46)
      .padding(.horizontal, 14).padding(.vertical, 9)
      .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    warnings
    HStack(spacing: 10) {
      Button {
        showingDetails.toggle()
      } label: {
        Label(text("review.details"), systemImage: "info.circle")
          .labelStyle(.iconOnly).font(.title2).frame(width: 26, height: 26)
          .contentShape(Circle())
      }.buttonStyle(.plain).foregroundStyle(.secondary)
        .help(text("review.details"))
        .popover(isPresented: $showingDetails) {
          details.onExitCommand { showingDetails = false }
        }
      Spacer()
      Button(text("cancel"), role: .cancel) {
        if showingDetails { showingDetails = false } else { dismiss() }
      }.keyboardShortcut(.cancelAction).disabled(editingProject != nil)
      Button(text("start")) { start() }.buttonStyle(.borderedProminent)
        .disabled(editingProject != nil || plan.insufficient || projects?.ready != true)
    }.controlSize(.large).padding(.top, 4)
  }
  @ViewBuilder var running: some View {
    TransferMark(size: 58).padding(.top, 16)
    Text(text(stopping ? "stopping" : "transferring")).font(.title2.bold())
    ProgressView(value: Double(processed), total: Double(plan.chats.count)).progressViewStyle(
      .linear)
    Text(text("processed", text.number(processed), text.number(plan.chats.count))).monospacedDigit()
    Button(text("stop")) {
      stopping = true
      job?.cancel()
    }.disabled(stopping).controlSize(.large).help(text("stop.note"))
  }
  private func status(_ outcome: TransferResult) -> (symbol: String, title: String, color: Color) {
    if outcome.summary.uncertain > 0 || outcome.summary.pendingDates > 0 || outcome.failure != nil
      || outcome.sidebar == .pending
    {
      return ("exclamationmark.triangle.fill", text("attention"), .orange)
    }
    if outcome.stopped { return ("pause.circle.fill", text("stopped"), .orange) }
    if outcome.summary.allSkipped { return ("tray", text("noneImported"), .secondary) }
    return ("checkmark.circle.fill", text("finished"), .green)
  }

  @ViewBuilder func complete(_ outcome: TransferResult) -> some View {
    let report = outcome.summary
    let state = status(outcome)
    Image(systemName: state.symbol)
      .font(.system(size: 48)).foregroundStyle(state.color).accessibilityHidden(true)
    Text(state.title).font(.title2.bold())
    VStack(spacing: 10) {
      if !report.allSkipped { metric("verified", text.number(report.verified)) }
      if report.skipped > 0 {
        metric("skipped", text.number(report.skipped)).help(text("skipped.note"))
      }
      if report.uncertain > 0 { metric("uncertain", text.number(report.uncertain)) }
      if report.remaining > 0 {
        metric("remaining", text.number(report.remaining))
      }
    }.padding(16).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    if let error = outcome.failure {
      Text(error).textSelection(.enabled).foregroundStyle(.secondary)
    }
    if outcome.sidebar == .pending {
      Text(text("sidebar.pending")).foregroundStyle(.secondary)
    } else if outcome.sidebar == .saved {
      Label(text("sidebar.done"), systemImage: "sidebar.left").foregroundStyle(.secondary)
        .help(text("sidebar.refresh"))
    }
    if report.pendingProjects > 0 {
      Text(text("project.pending", text.number(report.pendingProjects))).foregroundStyle(.secondary)
    }
    if report.pendingDates > 0 {
      Text(text("dates.pending", text.number(report.pendingDates))).foregroundStyle(.secondary)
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

// Keep edits local until Done. Creating a project remains part of a successful import.
private struct NewProjectButton: View {
  let destination: ProjectDestination
  let source: Project
  let text: L10n
  @Binding var plan: ProjectPlan?
  @Binding var editing: Project?
  @State private var draft = ""
  @FocusState private var focused: Bool

  private var isPresented: Binding<Bool> {
    Binding(
      get: { editing == source },
      set: { if !$0 && editing == source { editing = nil } })
  }

  private var name: String? { plan?.proposedName(draft, for: destination.root) }

  private func save() {
    guard let name, editing == source else { return }
    plan?.nameNewProject(name, for: destination.root)
    editing = nil
  }

  var body: some View {
    Button(text("project.new")) {
      draft = destination.name
      editing = source
    }
    .buttonStyle(.bordered).controlSize(.small).fixedSize()
    .popover(isPresented: isPresented) {
      VStack(alignment: .leading, spacing: 12) {
        Text(text("project.onImport")).font(.headline)
        VStack(alignment: .leading, spacing: 6) {
          TextField(text("project.name"), text: $draft)
            .textFieldStyle(.roundedBorder).focused($focused).onSubmit(save)
          if name == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(text("project.duplicate")).foregroundStyle(.red).font(.caption)
          }
          Label(text.detail(.folder(destination.root)), systemImage: "folder")
            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).font(.caption)
            .help(destination.root)
        }
        HStack {
          Spacer()
          Button(text("cancel"), role: .cancel) { editing = nil }.keyboardShortcut(.cancelAction)
          Button(text("done"), action: save).keyboardShortcut(.defaultAction).disabled(name == nil)
        }
      }
      .frame(width: 294).padding(16).controlSize(.regular)
      .onAppear { focused = true }
    }
  }
}
