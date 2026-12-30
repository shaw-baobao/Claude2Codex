import Foundation
import SQLite3

// Give each thread the opposite creation and last-message order. Exercise both
// list implementations in a new service, not just the transfer report.
func checkImportDates() throws {
  try checkImportDates(under: FileManager.default.temporaryDirectory)
  try checkImportDates(under: URL(fileURLWithPath: "/private/tmp", isDirectory: true))
}

private func checkImportDates(under base: URL) throws {
  let fm = FileManager.default
  let home = base.appendingPathComponent("date-tests-\(UUID())")
  try fm.createDirectory(
    at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? fm.removeItem(at: home) }
  let cwd = home.appendingPathComponent("demo")
  let codex = home.appendingPathComponent(".codex")
  let sources = Catalog(home: home).root.appendingPathComponent("demo")
  for dir in [cwd, codex, sources] {
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  }
  for (start, end) in [(1, 6), (2, 4), (3, 5)] {
    let id = UUID().uuidString.lowercased()
    var bytes = Data()
    for (role, day) in [("user", start), ("assistant", end)] {
      let item: Object = [
        "sessionId": id, "cwd": cwd.path, "type": role, "uuid": UUID().uuidString,
        "timestamp": "2024-11-0\(day)T09:59:19.462+08:00",
        "message": ["role": role, "content": "\(role) \(day)"],
      ]
      bytes.append(try JSONSerialization.data(withJSONObject: item))
      bytes.append(10)
    }
    bytes.append(Data("{\"type\":\"cost-state\",\"timestamp\":\"2025-01-01T00:00:00Z\"}\n".utf8))
    try bytes.write(to: sources.appendingPathComponent(id + ".jsonl"))
  }
  let chats = try Catalog(home: home).scan().0
  var batch = try Batch(home: home)
  do {
    let api = try Bridge(home: home)
    try batch.run(chats, api, plan: ProjectPlan(chats, existing: [])) { _ in }
  }
  precondition(batch.records.count == 3 && batch.records.allSatisfy { $0.datesRestored == true })
  let ids = batch.records.map { $0.thread! }
  let project = batch.records[0].destination!.id!
  let expected = chats.map { Int($0.lastMessage!.timeIntervalSince1970) }

  func list(_ api: Bridge, projectOnly: Bool = false) throws -> [Object] {
    var request: Object = ["sortKey": "updated_at", "sourceKinds": ["vscode"]]
    if projectOnly { request["projectId"] = project }
    return try api.call("thread/list", request)["data"] as! [Object]
  }
  func verify(_ api: Bridge) throws {
    for byProject in [false, true] {
      let rows = try list(api, projectOnly: byProject)
      precondition(rows.compactMap { $0["id"] as? String } == ids)
      precondition(rows.compactMap { $0["updatedAt"] as? Int } == expected)
      for (i, row) in rows.enumerated() {
        let first = Transcript.dates(in: batch.folder.appendingPathComponent("\(i).jsonl"))!
          .lowerBound
        precondition(row["createdAt"] as? Int == Int(first.timeIntervalSince1970))
      }
    }
  }
  let api = try Bridge(home: home)
  try verify(api)
  let files = try list(api).map { URL(fileURLWithPath: $0["path"] as! String) }
  // Simulate an older report and first open. The service appends settings even
  // without a user turn. This tests index repair without sending a prompt.
  batch.records[0].datesRestored = nil
  try batch.save()
  // Reopen through the directory listing, just like Transfer History. On macOS
  // this can return /private/tmp even if the original URL used /tmp.
  let folders = try fm.contentsOfDirectory(
    at: Batch.base(home), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
  precondition(folders.count == 1)
  var history = try Batch(folder: folders[0])
  for id in ids.prefix(2) {
    _ = try api.call(
      "thread/resume",
      [
        "threadId": id, "cwd": cwd.path, "sandbox": "read-only", "approvalPolicy": "never",
      ])
    _ = try api.call("thread/unsubscribe", ["threadId": id])
  }
  let reader = try Bridge(home: home)
  let before = try Data(contentsOf: files[0])
  let untouched = try Data(contentsOf: files[2])
  let changed = try list(reader, projectOnly: true)
  precondition(changed[0]["updatedAt"] as! Int > expected[0])
  // An aborted transaction must not change the chat or its timestamps.
  var db: OpaquePointer?
  let database = codex.appendingPathComponent("state_5.sqlite")
  precondition(sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
  defer { sqlite3_close(db) }
  precondition(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
  let locked = try history.restoreDates(reader)
  precondition(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
  let afterLock = try Data(contentsOf: files[0])
  precondition(locked == 1 && before == afterLock)
  let count = try history.restoreDates(reader)
  let after = try Data(contentsOf: files[0])
  let other = try Data(contentsOf: files[2])
  precondition(count == 3 && before == after && untouched == other)
  let backups = try fm.contentsOfDirectory(atPath: batch.folder.path).filter {
    $0.contains(".dates.")
  }
  precondition(backups.count == 5)
  let repeated = try history.restoreDates(reader)
  let again = try fm.contentsOfDirectory(atPath: batch.folder.path).filter {
    $0.contains(".dates.")
  }
  precondition(repeated == 3 && Set(backups) == Set(again))
  try verify(Bridge(home: home))
  // Make a valid-looking new turn after the marker. Never date that turn back
  // to the import, even when the source still exists and the project matches.
  let output = try FileHandle(forWritingTo: files[0])
  try output.seekToEnd()
  let next =
    #"{"type":"event_msg","timestamp":"2026-01-01T00:00:00Z","payload":{"type":"task_started","turn_id":"later"}}"#
  try output.write(contentsOf: Data((next + "\n").utf8))
  try output.close()
  let replied = try Data(contentsOf: files[0])
  let when = try files[0].resourceValues(forKeys: [.contentModificationDateKey])
    .contentModificationDate
  history.records[1].thread = ids[2]
  let safe = try history.restoreDates(reader)
  let kept = try Data(contentsOf: files[0])
  let sameDate = try files[0].resourceValues(forKeys: [.contentModificationDateKey])
    .contentModificationDate
  precondition(safe == 1 && kept == replied && sameDate == when)
  print(
    "PASS: original dates in both lists, first open, lock, retry, later turn and mismatched history (\(base.lastPathComponent))"
  )
}
