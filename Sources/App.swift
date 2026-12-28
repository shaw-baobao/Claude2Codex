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
  @State private var project = ""
  @State private var query = ""
  @State private var busy = false
  @State private var status = "准备扫描"
  @State private var confirm = false
  @State private var history = false
  @State private var batches = [URL]()
  @State private var undo: URL?
  let home = FileManager.default.homeDirectoryForCurrentUser
  var visible: [Chat] {
    chats.filter {
      (project.isEmpty || project == $0.cwd)
        && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
    }
  }
  var projects: [String] { Array(Set(chats.map(\.cwd))).sorted() }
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
      DispatchQueue.main.async {
        chats = rows
        selection = []
        project = ""
        query = ""
      }
      return "找到 \(rows.count) 条对话 · 另有 \(excluded) 个主目录文件缺少可用正文、路径或无法读取"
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
          Text("所有项目（\(projects.count)）").tag("")
          ForEach(projects, id: \.self) { path in
            Text((path as NSString).abbreviatingWithTildeInPath).tag(path)
          }
        }.frame(maxWidth: 420)
        Spacer()
        TextField("搜索对话标题", text: $query).textFieldStyle(.roundedBorder).frame(width: 230)
      }
      HStack {
        Button("选中当前列表") { selection.formUnion(visible.map(\.id)) }
        Button("清空全部选择") { selection = [] }.disabled(selection.isEmpty)
        Spacer()
        Text("当前列表 \(visible.count) 条 · 共选中 \(selection.count) 条").foregroundStyle(.secondary)
      }
      List(visible) { chat in
        Toggle(
          isOn: Binding(
            get: { selection.contains(chat.id) },
            set: { value in
              if value { selection.insert(chat.id) } else { selection.remove(chat.id) }
            })
        ) {
          VStack(alignment: .leading, spacing: 4) {
            Text(chat.title).lineLimit(1)
            Text((chat.cwd as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(
              .secondary
            ).lineLimit(1).truncationMode(.middle)
          }.padding(.vertical, 4)
        }.toggleStyle(.checkbox).help(chat.title)
      }.listStyle(.inset(alternatesRowBackgrounds: true)).clipShape(
        RoundedRectangle(cornerRadius: 10)
      )
      .overlay {
        if visible.isEmpty { Text(busy ? "正在处理…" : "没有匹配的对话").foregroundStyle(.secondary) }
      }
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
