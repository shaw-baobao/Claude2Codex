import Foundation

let fm = FileManager.default
let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
  .appendingPathComponent(UUID().uuidString)
defer { try? fm.removeItem(at: home) }
try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
let projects = home.appendingPathComponent(".claude/projects")
for n in 0..<12 {
  let project = projects.appendingPathComponent("test-\(n%2)")
  let cwd: URL
  switch n {
  case 0, 1:
    cwd = home.appendingPathComponent(
      "Library/Application Support/Claude/scratch-workspaces/session/scratch-\(n)")
  case 2, 3:
    cwd = home.appendingPathComponent("project-0/.claude/worktrees/test-\(n)")
  default:
    cwd = home.appendingPathComponent("project-\(n%2)")
  }
  try fm.createDirectory(at: project, withIntermediateDirectories: true)
  try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
  let id = UUID().uuidString.lowercased()
  let lines = try ["user", "assistant"].map { role -> String in
    let data: Object = [
      "sessionId": id, "timestamp": "2024-02-21T01:01:01Z", "type": role, "uuid": UUID().uuidString,
      "cwd": cwd.path, "message": ["role": role, "content": "Hello \(role) \(n)"],
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
  }
  try (lines.joined(separator: "\n") + "\n").write(
    to: project.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
}
let api = try Bridge(testHome: home)
let chats = try Catalog(home: home).scan().0
print("Detected", chats.count)
precondition(chats.count == 12)
let sections = ProjectSection.sections(chats)
precondition(sections.count == 3 && sections.last?.id == .temporary)
precondition(sections.last?.chats.count == 2 && chats.filter(\.isWorktree).count == 2)
precondition(
  sections.first { $0.id == .folder(home.appendingPathComponent("project-0").path) }?.chats.count
    == 6)
precondition(chats.allSatisfy { $0.item["cwd"] as? String == $0.cwd })
var batch = try Batch(home: home)
try batch.run(chats, api) { print("Processed", $0) }
precondition(batch.records.allSatisfy { $0.status == "verified" })
for (i, r) in batch.records.enumerated() {
  precondition(
    fm.contentsEqual(
      atPath: r.path, andPath: batch.folder.appendingPathComponent("\(i).jsonl").path))
  let t = try api.call("thread/read", ["threadId": r.thread!, "includeTurns": true])
  let body = String(decoding: try JSONSerialization.data(withJSONObject: t), as: UTF8.self)
  precondition(body.contains("Hello user") && body.contains("Hello assistant"))
  let original = chats[i]
  precondition((t["thread"] as? Object)?["cwd"] as? String == original.cwd)
  precondition(body.contains(original.title))
}
let duplicates = try api.migrate(chats)
precondition(duplicates.isEmpty)
var reload = try Batch(folder: batch.folder)
try reload.archive(api)
let result = try api.call("thread/list", ["archived": true, "sourceKinds": ["vscode"]])
precondition((result["data"] as? [Object])?.count == 12)
print("PASS: backup, migration, readback, duplicate suppression, archive")

let samples = [
  "Hello world", "Hello  world", "<scheduled-task name=\"test\" file=\"a\">",
  "<scheduled-task name=\"test\" file=\"b\">", "<system-reminder>", "Hello world",
].enumerated().map { n, text in
  Chat(
    id: String(n), cwd: n == 5 ? "/b" : "/a", title: text,
    modified: Date(timeIntervalSince1970: Double(n)))
}
let groups = ChatGroup.groups(samples)
precondition(groups.map { $0.chats.count } == [1, 1, 2, 2])
precondition(groups[2].id.label == "test")
var chosen: Set<String> = ["2", "3", "5"]
groups[2].latestOnly(&chosen)
precondition(chosen == ["3", "5"])
print("PASS: project boundaries, normalized titles, task names and latest selection")

let paths = [
  "/one/scratch-2025", "/other/scratch-2025", "/one/.claude/worktrees-a/foo",
  "/one/.claude/worktrees/",
]
precondition(paths.allSatisfy { Project(cwd: $0) == .folder($0) })
precondition(Project(cwd: "/one/.claude/worktrees/task/src") == .folder("/one"))
let distinct = paths.map { Chat(id: $0, cwd: $0, title: "Same name", modified: .distantPast) }
precondition(ProjectSection.sections(distinct).count == paths.count)
let testSections = ProjectSection.sections(samples)
let closed = ConversationRow.rows(testSections, expanded: [], openGroups: [])
precondition(closed.count == 2)
let expanded = Set(testSections.map(\.id))
let unfolded = ConversationRow.rows(testSections, expanded: expanded, openGroups: [])
precondition(unfolded.count == 6)
let allRows = ConversationRow.rows(
  testSections, expanded: expanded, openGroups: Set(groups.map(\.id)))
precondition(Set(allRows.map(\.id)).count == allRows.count)
let leafIDs = allRows.compactMap { row -> String? in
  if case .chat(let chat, _) = row { return chat.id }
  return nil
}
precondition(leafIDs.sorted() == samples.map(\.id).sorted())
print("PASS: distinct project paths, scratch, worktrees and identity across expansion")

let reminder = "<system-reminder>" + String(repeating: "system", count: 60) + "</system-reminder>"
precondition(Chat.displayText(reminder) == nil)
precondition(Chat.displayText(reminder + "\n" + reminder + "  实际问题") == "实际问题")
precondition(Chat.displayText("<pasted_content>example</pasted_content> 问题") == "问题")
precondition(
  Chat.displayText("<command-name>/run</command-name><command-args>任务</command-args>") == "任务")
precondition(Chat.displayText("<html>example</html>") == "<html>example</html>")
let file = projects.appendingPathComponent("test-0/preview.jsonl")
func preview(_ entries: [Object]) throws -> Chat? {
  var data = Data()
  for entry in entries {
    data.append(try JSONSerialization.data(withJSONObject: entry))
    data.append(10)
  }
  try data.write(to: file)
  return Catalog(home: home).preview(file)
}
let original: Object = ["type": "user", "cwd": "/first", "message": ["content": reminder]]
let skipped: Object = [
  "type": "user", "isMeta": true, "cwd": "/meta", "message": ["content": "skip me"],
]
let next: Object = [
  "type": "user", "cwd": "/second",
  "message": ["content": [["type": "text", "text": reminder], ["type": "text", "text": "问题"]]],
]
let plain = try preview([original, skipped, next])
precondition(
  plain?.cwd == "/first" && plain?.label == "问题" && plain?.title == String(reminder.prefix(160)))
let fallback = try preview([original])
precondition(fallback?.label == "系统提醒")
print("PASS: skip wrappers across blocks and messages, keep source cwd and fallback")
precondition(Chat.displayText("<pasted_content type=\"text\">原文</pasted_content>") == "原文")
precondition(Chat.displayText("<pasted_content_example>原文") == "<pasted_content_example>原文")
