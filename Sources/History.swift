import SwiftUI

struct HistoryEntry: Identifiable {
  let id: URL
  let date: Date
  let summary: Summary?
  let canArchive: Bool
  let canRepair: Bool
  init(_ folder: URL) {
    id = folder
    date = Date(
      timeIntervalSince1970: Double(folder.lastPathComponent.prefix(while: { $0.isNumber })) ?? 0)
    let records = try? Batch(folder: folder).records
    summary = records.map { Summary($0) }
    canRepair = records?.contains { $0.status == "verified" && $0.destination?.id != nil } == true
    canArchive = records?.contains { $0.thread != nil && $0.status != "archived" } == true
  }
}

struct HistorySheet: View {
  private enum Action: String {
    case archive
    case retry = "project.retry"
    case dates = "dates.restore"
  }

  let home: URL
  let text: L10n
  @Environment(\.dismiss) private var dismiss
  @State private var items = [HistoryEntry]()
  @State private var chosen: (item: HistoryEntry, action: Action)?
  @State private var repairing: HistoryEntry?
  @State private var busy = true
  @State private var message: String?

  private func load() async {
    busy = true
    let root = Batch.base(home)
    do {
      items = try await Task.detached(priority: .userInitiated) {
        if !FileManager.default.fileExists(atPath: root.path) { return [HistoryEntry]() }
        return try FileManager.default.contentsOfDirectory(
          at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )
        .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        .map(HistoryEntry.init).sorted { $0.date > $1.date }
      }.value
    } catch { message = text.error(error) }
    busy = false
  }
  private func update(_ item: HistoryEntry, _ action: Action) {
    busy = true
    message = nil
    let root = home
    Task {
      do {
        let restored = try await Task.detached(priority: .userInitiated) { () -> Int? in
          var batch = try Batch(folder: item.id)
          let api = try Bridge(home: root)
          switch action {
          case .archive: try batch.archive(api)
          case .retry: try batch.retryProjects(api)
          case .dates: return try batch.restoreDates(api)
          }
          return nil
        }.value
        if let restored {
          let skipped = max(0, (item.summary?.verified ?? 0) - restored)
          message = text("dates.result", text.number(restored), text.number(skipped))
        }
      } catch { message = text.error(error) }
      await load()
    }
  }

  private func historyRow(_ item: HistoryEntry) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(text.date(item.date)).fontWeight(.medium)
      if let result = item.summary {
        Text(
          text(
            "history.counts", text.number(result.verified), text.number(result.skipped),
            text.number(result.uncertain), text.number(result.archived))
        )
        .font(.caption).foregroundStyle(.secondary)
      } else {
        Text(text("missing.report")).foregroundStyle(.orange).font(.callout)
      }
    }.accessibilityElement(children: .combine)
  }

  private func actions(_ item: HistoryEntry) -> some View {
    HStack(spacing: 8) {
      if item.canRepair {
        Button(text("sidebar.repair")) { repairing = item }
      }
      if let count = item.summary?.pendingProjects, count > 0 {
        Button(text("project.retry")) { chosen = (item, .retry) }
      }
      if let count = item.summary?.verified, count > 0 {
        Button(text("dates.restore")) { chosen = (item, .dates) }
      }
      Button(text("backup")) {
        if !NSWorkspace.shared.open(item.id) { message = text("open.error") }
      }.help(text("backup.help"))
      Button(text("archive")) {
        chosen = (item, .archive)
      }.disabled(!item.canArchive)
    }.fixedSize()
  }

  private func row(_ item: HistoryEntry) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        historyRow(item).fixedSize()
        Spacer(minLength: 12)
        actions(item)
      }
      VStack(alignment: .leading, spacing: 8) {
        historyRow(item)
        actions(item)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.padding(.vertical, 10).accessibilityElement(children: .contain)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label(text("history"), systemImage: "clock.arrow.circlepath").font(.title2.bold())
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(items) { item in
            if item.id != items.first?.id { Divider() }
            row(item)
          }
        }.padding(.horizontal, 16)
      }.disabled(busy)
        .overlay {
          if busy {
            ProgressView()
          } else if items.isEmpty {
            ContentUnavailableView(text("history.empty"), systemImage: "clock.arrow.circlepath")
          }
        }
      HStack {
        if let message { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
        Spacer()
        Button(text("done")) { dismiss() }.keyboardShortcut(.defaultAction).disabled(busy)
      }
    }.frame(width: 680, height: 380).padding(24)
      .interactiveDismissDisabled(busy)
      .task { await load() }
      .sheet(item: $repairing) { item in
        SidebarRepairSheet(home: home, folder: item.id, text: text)
      }
      .alert(
        text(chosen?.action == .archive ? "archive.title" : chosen?.action.rawValue ?? "history"),
        isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
        presenting: chosen
      ) { selection in
        Button(text("cancel"), role: .cancel) {}
        Button(text(selection.action.rawValue)) { update(selection.item, selection.action) }
      } message: { selection in
        switch selection.action {
        case .archive: Text(text("archive.note"))
        case .retry:
          Text(
            text("project.retry.note", text.number(selection.item.summary?.pendingProjects ?? 0)))
        case .dates: Text(text("dates.note"))
        }
      }
  }
}

private struct SidebarRepairSheet: View {
  let home: URL
  let folder: URL
  let text: L10n
  @Environment(\.dismiss) private var dismiss
  @State private var preview: SidebarRepair.Preview?
  @State private var busy = true
  @State private var complete = false
  @State private var error: String?

  private func check(_ approved: SidebarRepair.Preview? = nil) async {
    busy = true
    error = nil
    let root = home
    let batchFolder = folder
    do {
      let result = try await Task.detached(priority: .userInitiated) {
        let batch = try Batch(folder: batchFolder)
        let repair = try SidebarRepair(batch: batch, api: Bridge(home: root))
        return try repair.prepare(confirming: approved).preview
      }.value
      preview = result
      complete = approved != nil && result.count > 0
    } catch {
      self.error = text.error(error)
      if (error as? Problem)?.text != "sidebar.busy" { preview = nil }
    }
    busy = false
  }

  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: complete ? "checkmark.circle.fill" : "sidebar.left")
        .font(.system(size: 36)).foregroundStyle(.tint).accessibilityHidden(true)
      Text(text(complete ? "sidebar.done" : "sidebar.repair")).font(.title2.bold())
      if busy {
        ProgressView().controlSize(.small)
      } else if let preview, preview.count > 0 {
        Text(preview.names.joined(separator: " · ")).fontWeight(.medium).lineLimit(2)
        Text(text.count(preview.count)).foregroundStyle(.secondary)
        if error == nil {
          Text(text(complete ? "sidebar.refresh" : "sidebar.note")).font(.callout).foregroundStyle(
            .secondary)
        }
      } else if error == nil {
        Text(text("sidebar.current")).foregroundStyle(.secondary)
      }
      if let error { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
      HStack {
        let canApply = preview.map { $0.count > 0 } == true && !complete
        Button(text(canApply ? "cancel" : "done")) { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        if canApply {
          Button(text("sidebar.repair")) {
            guard let preview, !busy else { return }
            Task { await check(preview) }
          }.keyboardShortcut(.defaultAction)
        } else if complete {
          Button(text("open.codex")) {
            guard let url = Bridge.desktopURL, NSWorkspace.shared.open(url) else {
              error = text("open.error")
              return
            }
            dismiss()
          }.keyboardShortcut(.defaultAction)
        }
      }.disabled(busy)
    }
    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    .padding(24).frame(width: 422)
    .interactiveDismissDisabled(busy).task { await check() }
  }
}
