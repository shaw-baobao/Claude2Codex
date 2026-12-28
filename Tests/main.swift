import Foundation

let fm = FileManager.default
let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
  .appendingPathComponent(UUID().uuidString)
defer { try? fm.removeItem(at: home) }
try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
let projects = home.appendingPathComponent(".claude/projects")
for n in 0..<12 {
  let project = projects.appendingPathComponent("test-\(n%2)")
  let cwd = home.appendingPathComponent("project-\(n%2)")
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
}
let duplicates = try api.migrate(chats)
precondition(duplicates.isEmpty)
var reload = try Batch(folder: batch.folder)
try reload.archive(api)
let result = try api.call("thread/list", ["archived": true, "sourceKinds": ["vscode"]])
precondition((result["data"] as? [Object])?.count == 12)
print("PASS: backup, migration, readback, duplicate suppression, archive")
