import SwiftUI

@main struct Claude2Codex: App {
  var body: some Scene {
    Window("Claude2Codex", id: "main") { Content().frame(minWidth: 760, minHeight: 530) }
      .defaultSize(width: 930, height: 660)
  }
}

struct Content: View {
  @State private var chats = [Chat]()
  @State private var selection = Set<String>()
  @State private var project: Project?
  @State private var sections = [ProjectSection]()
  @State private var displayed = [ProjectSection]()
  @State private var query = ""
  @State private var busy = false
  @State private var status = "准备扫描"
  @State private var confirm = false
  @State private var history = false
  @State private var batches = [URL]()
  @State private var undo: URL?
  let home = FileManager.default.homeDirectoryForCurrentUser
  func refreshFilter() {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matching = sections.filter { project == nil || project == $0.id }
    displayed =
      term.isEmpty
      ? matching
      : ProjectSection.sections(
        matching.flatMap(\.chats).filter {
          $0.label.localizedCaseInsensitiveContains(term)
        })
    expanded = term.isEmpty && project == nil ? [] : Set(displayed.map(\.id))
    openGroups = []
  }
  func perform(_ message: String, _ task: @escaping () throws -> String) {
    busy = true
    status = message
    DispatchQueue.global(qos: .userInitiated).async {
      let result: String
      do { result = try task() } catch {
        result = "操作中断 · " + error.localizedDescription + " 请检查批次记录。"
      }
      DispatchQueue.main.async {
        status = result
        busy = false
        refreshHistory()
      }
    }
  }
  func refreshHistory() {
    batches =
      ((try? FileManager.default.contentsOfDirectory(
        at: Batch.base(home), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
      .filter {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("results.json").path)
      }.sorted { $0.lastPathComponent > $1.lastPathComponent }
  }
  func scan() {
    perform("正在扫描本机 Claude Code 记录…") {
      let (rows, excluded) = try Catalog(home: home).scan()
      let grouped = ProjectSection.sections(rows)
      DispatchQueue.main.async {
        chats = rows
        selection = []
        project = nil
        sections = grouped
        displayed = grouped
        query = ""
        expanded = []
        openGroups = []
      }
      return excluded == 0
        ? "共 \(rows.count) 条对话，导入时保留各自的原始目录。"
        : "找到 \(rows.count) 条对话，另有 \(excluded) 个文件缺少可用正文、路径或无法读取。"
    }
  }
  func migrate() {
    let chosen = chats.filter { selection.contains($0.id) }
    perform("正在备份并导入 \(chosen.count) 条对话…") {
      let api = try Bridge()
      var batch = try Batch(home: home)
      try batch.run(chosen, api) { count in
        DispatchQueue.main.async { status = "已处理 \(count) / \(chosen.count)" }
      }
      let ok = batch.records.filter { $0.status == "verified" }.count
      let skipped = batch.records.filter { $0.status == "skipped" }.count
      DispatchQueue.main.async { selection = [] }
      return "已核对 \(ok) 条 · 跳过 \(skipped) 条 · 需检查 \(chosen.count-ok-skipped) 条。请在 Codex 中打开对应项目。"
    }
  }
  @State private var expanded = Set<Project>()
  @State private var openGroups = Set<ChatGroup.Key>()

  func check(_ rows: [Chat]) -> some View {
    let ids = Set(rows.map(\.id))
    let count = selection.intersection(ids).count
    let all = count == ids.count
    return Button {
      if all { selection.subtract(ids) } else { selection.formUnion(ids) }
    } label: {
      Image(systemName: all ? "checkmark.square.fill" : count > 0 ? "minus.square.fill" : "square")
        .font(.system(size: 16)).foregroundStyle(count > 0 ? Color.accentColor : Color.secondary)
    }.buttonStyle(.plain).accessibilityLabel("已选 \(count) / \(ids.count)").help(
      all ? "取消选择" : "选中全部 \(ids.count) 条")
  }
  func disclosure(_ name: String, _ isOpen: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(
        width: 16, height: 22
      ).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel((isOpen ? "折叠" : "展开") + name)
  }
  func timestamp(_ chat: Chat) -> some View {
    Text(chat.modified.formatted(.dateTime.year().month(.twoDigits).day().hour().minute().second()))
      .font(.caption.monospacedDigit()).foregroundStyle(.secondary).help("记录文件最后修改时间")
  }
  func single(_ chat: Chat, nested: Bool) -> some View {
    HStack(spacing: 10) {
      check([chat])
      if chat.isWorktree {
        Label("工作树", systemImage: "arrow.triangle.branch")
          .font(.caption).foregroundStyle(.secondary).fixedSize()
          .help((chat.cwd as NSString).abbreviatingWithTildeInPath)
      }
      if chat.category == "定时任务" { Image(systemName: "clock").foregroundStyle(.orange) }
      Text(chat.label).lineLimit(1).help(chat.label)
      Spacer()
      timestamp(chat)
    }.padding(.leading, nested ? 66 : 40).padding(.vertical, 5)
  }
  func cluster(_ group: ChatGroup) -> some View {
    let key = group.id
    let rows = group.chats
    let open = openGroups.contains(key)
    let selected = rows.lazy.filter { selection.contains($0.id) }.count
    return HStack(spacing: 10) {
      disclosure(key.label, open) {
        if open { openGroups.remove(key) } else { openGroups.insert(key) }
      }
      check(rows)
      Image(
        systemName: key.category == "定时任务"
          ? "clock" : key.category == "系统提醒" ? "bell" : "bubble.left.and.bubble.right"
      )
      .foregroundStyle(.teal)
      Text(key.label).lineLimit(1).help(key.label)
      Text(selected > 0 ? "已选 \(selected) / \(rows.count)" : "\(rows.count) 条").font(
        .caption.bold()
      ).foregroundStyle(.secondary).fixedSize()
      Spacer()
      Button("仅选最新") { group.latestOnly(&selection) }.controlSize(.small).fixedSize()
      timestamp(rows[0])
    }.padding(.leading, 14).padding(.vertical, 5)
  }
  func section(_ section: ProjectSection) -> some View {
    let key = section.id
    let open = expanded.contains(key)
    let rows = section.chats
    let worktreeCount = rows.lazy.filter(\.isWorktree).count
    let count = rows.lazy.filter { selection.contains($0.id) }.count
    return HStack(spacing: 10) {
      disclosure(key.name, open) { if open { expanded.remove(key) } else { expanded.insert(key) } }
      check(rows)
      Image(
        systemName: key == .temporary
          ? "bubble.left.and.bubble.right" : (open ? "folder.fill" : "folder")
      )
      .foregroundStyle(key == .temporary ? Color.teal : Color.blue).frame(width: 20)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(key.name).font(.headline).lineLimit(1)
          if worktreeCount > 0 {
            Text("含 \(worktreeCount) 条工作树对话")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        Text(key.detail).font(.caption).foregroundStyle(.secondary)
          .lineLimit(1).truncationMode(.middle)
      }
      Spacer()
      Text(count > 0 ? "已选 \(count) / \(rows.count)" : "\(rows.count) 条")
        .foregroundStyle(.secondary).fixedSize()
      timestamp(rows[0])
    }.padding(.vertical, 6).help(key.detail)
  }
  var groupedList: some View {
    let rows = ConversationRow.rows(displayed, expanded: expanded, openGroups: openGroups)
    return List(rows) { row in
      switch row {
      case .section(let item): section(item)
      case .group(let item): cluster(item)
      case .chat(let item, let nested): single(item, nested: nested)
      }
    }.listStyle(.inset(alternatesRowBackgrounds: true)).clipShape(.rect(cornerRadius: 10))
      .overlay { if rows.isEmpty { Text(busy ? "正在处理…" : "没有匹配的对话").foregroundStyle(.secondary) } }
      .onChange(of: project) { refreshFilter() }
      .onChange(of: query) { refreshFilter() }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 14) {
        Image(systemName: "arrow.right.doc.on.clipboard").font(.system(size: 28)).foregroundStyle(
          .teal)
        VStack(alignment: .leading, spacing: 4) {
          Text("Claude2Codex").font(.title.bold())
          Text("将 Claude Code 对话导入 Codex 桌面版").foregroundStyle(.secondary)
        }
        Spacer()
        Button("迁移记录") {
          refreshHistory()
          history = true
        }
        Button {
          scan()
        } label: {
          Label("重新扫描", systemImage: "arrow.clockwise")
        }
      }
      HStack {
        Picker("项目", selection: $project) {
          Text("全部分组（\(sections.count)）").tag(nil as Project?)
          ForEach(sections) { item in
            Text(item.id == .temporary ? item.id.name : item.id.detail).tag(Optional(item.id))
          }
        }.frame(maxWidth: 420)
        Spacer()
        TextField("搜索对话标题", text: $query).textFieldStyle(.roundedBorder).frame(width: 230)
      }
      HStack {
        Button("展开项目") { expanded = Set(displayed.map(\.id)) }
        Button("全部折叠") {
          expanded = []
          openGroups = []
        }
        Button("全选含折叠项") { selection.formUnion(displayed.flatMap(\.chats).map(\.id)) }
        Button("清空全部选择") { selection = [] }.disabled(selection.isEmpty)
        Spacer()
        Text("筛选结果 \(displayed.reduce(0) { $0 + $1.chats.count }) 条 · 共选中 \(selection.count) 条")
          .foregroundStyle(.secondary)
      }
      groupedList
      HStack {
        if busy { ProgressView().controlSize(.small) }
        Text(status).textSelection(.enabled).lineLimit(3)
        Spacer()
        Button("导入 \(selection.count) 条对话") { confirm = true }.buttonStyle(.borderedProminent)
          .controlSize(.large).disabled(selection.isEmpty)
      }
    }.padding(24).disabled(busy).onAppear { scan() }
      .alert("导入到本机 Codex？", isPresented: $confirm) {
        Button("取消", role: .cancel) {}
        Button("备份并导入") { migrate() }
      } message: {
        Text(
          "将导入所有筛选范围内已勾选的 \(selection.count) 条对话，含当前隐藏的选择。原文件保留，另存明文备份。建议先关闭 Claude Code。撤销会归档新对话。")
      }
      .sheet(isPresented: $history) {
        VStack(alignment: .leading) {
          HStack {
            Text("迁移记录").font(.title2.bold())
            Spacer()
            Button("完成") { history = false }
          }
          Text("备份含原始对话和 results.json。归档会同时隐藏导入后新增的消息。").foregroundStyle(.secondary)
          List(batches, id: \.self) { folder in
            HStack {
              let epoch = Double(folder.lastPathComponent.prefix(10)) ?? 0
              Text(
                Date(timeIntervalSince1970: epoch).formatted(date: .abbreviated, time: .standard))
              Spacer()
              Button("查看备份") { NSWorkspace.shared.open(folder) }
              Button("归档此批") { undo = folder }
            }
          }.overlay { if batches.isEmpty { Text("暂无迁移记录") } }
        }.padding(20).frame(width: 580, height: 360)
          .alert(
            "归档本批次新建的对话？",
            isPresented: Binding(get: { undo != nil }, set: { if !$0 { undo = nil } }),
            presenting: undo
          ) { folder in
            Button("取消", role: .cancel) {}
            Button("归档") {
              history = false
              perform("正在归档…") {
                var batch = try Batch(folder: folder)
                try batch.archive(Bridge())
                return "本批次已归档 \(batch.records.filter{$0.status=="archived"}.count) 条对话。"
              }
            }
          }
      }
  }
}
