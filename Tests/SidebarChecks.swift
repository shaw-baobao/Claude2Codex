import Foundation
import SQLite3

func checkSidebar(_ batch: Batch, _ api: Bridge, _ main: CodexProject) throws {
  let fm = FileManager.default
  let repair = try SidebarRepair(batch: batch, api: api)
  let file = repair.file
  precondition(!fm.fileExists(atPath: file.path))
  precondition(repair.members.count == 10)  // Two temporary chats are projectless.
  let host = "local:" + repair.codex.path
  let existing = "local-fixture"
  let project: Object = [
    "name": main.name, "rootPaths": main.roots, "id": existing,
    "createdAt": 10, "updatedAt": 20,
  ]
  let ids = repair.members.filter { $0.project.id == main.id }.map(\.thread)
  let protected: Object = ["projectId": "another", "projectKind": "local"]
  let original: Object = [
    "local-projects": [existing: project],
    "project-order": [existing, "remote"],
    "app-server-project-id-by-legacy-project-id-by-host": [host: [existing: main.id]],
    "thread-project-assignments": [ids[0]: protected],
    "thread-project-membership-host-ids": [ids[1]: "remote"],
    "projectless-thread-ids": [ids[2]],
  ]
  func encode(_ value: Object) throws -> Data {
    try JSONSerialization.data(
      withJSONObject: value, options: [.withoutEscapingSlashes, .sortedKeys])
  }
  func reject(_ run: () throws -> Void, _ reason: String) {
    do {
      try run()
      preconditionFailure("Unsafe sidebar change accepted")
    } catch {
      precondition((error as? Problem)?.text == reason)
    }
  }
  func backups() throws -> [URL] {
    try fm.contentsOfDirectory(at: batch.folder, includingPropertiesForKeys: nil)
      .filter { $0.lastPathComponent.hasPrefix("Sidebar-") }
  }

  let stale = repair.codex.appendingPathComponent(".codex-global-state.json")
  let staleBytes = try encode(original)
  try staleBytes.write(to: stale, options: .withoutOverwriting)
  reject({ _ = try repair.prepare() }, "sidebar.unsupported")
  try fm.createSymbolicLink(at: file, withDestinationURL: stale)
  reject({ _ = try repair.prepare() }, "sidebar.unsupported")
  try fm.removeItem(at: file)
  var db: OpaquePointer?
  precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
  defer { sqlite3_close(db) }
  func sql(_ command: String) {
    precondition(sqlite3_exec(db, command, nil, nil, nil) == SQLITE_OK)
  }
  sql(
    """
    CREATE TABLE settings (scope TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL,
      PRIMARY KEY (scope,key)) WITHOUT ROWID;
    INSERT INTO settings VALUES ('global','pinned-project-ids','["remote"]');
    INSERT INTO settings VALUES ('elsewhere','local-projects','untouched');
    """)
  reject({ _ = try repair.prepare() }, "sidebar.unsupported")
  sql("PRAGMA user_version=1")
  reject({ _ = try repair.prepare() }, "sidebar.unsupported")
  for (key, value) in original {
    let encoded = try JSONSerialization.data(
      withJSONObject: value, options: [.withoutEscapingSlashes])
    let escaped = String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: "'", with: "''")
    sql("INSERT INTO settings VALUES ('global','\(key)','\(escaped)')")
  }
  let store = try SidebarStore(file, writable: true)
  let before = try store.read()
  let preview = try repair.prepare()
  let bytes = try SidebarStore.data(before)
  precondition(
    preview.preview.count == 7 && preview.preview.names.count == 3 && bytes == staleBytes)
  let initialBackups = try backups()
  precondition(initialBackups.isEmpty)
  reject(
    {
      try store.commit(before, edited: preview.data) { _ in throw Problem("mock.backup") }
    }, "mock.backup")
  sql("BEGIN IMMEDIATE")
  reject({ try store.commit(before, edited: preview.data) { _ in } }, "sidebar.busy")
  sql("ROLLBACK")
  // A reader allows all UPDATE statements but blocks COMMIT in rollback journal mode.
  sql("BEGIN; SELECT value FROM settings WHERE scope='elsewhere';")
  reject({ try store.commit(before, edited: preview.data) { _ in } }, "sidebar.busy")
  sql("ROLLBACK")
  let rolledBack = try store.read()
  precondition(rolledBack == before)
  sql(
    "UPDATE settings SET value='[\"\(ids[2])\",\"\(ids[3])\"]' WHERE key='projectless-thread-ids'")
  reject({ try store.commit(before, edited: preview.data) { _ in } }, "sidebar.changed")
  reject({ _ = try repair.prepare(confirming: preview.preview) }, "sidebar.changed")
  sql("UPDATE settings SET value='[\"\(ids[2])\"]' WHERE key='projectless-thread-ids'")
  var conflict = original
  let other = repair.members.first { $0.project.id != main.id }!
  conflict["local-projects"] = [
    existing: project, "dup": ["id": "dup", "name": "conflict", "rootPaths": [other.root]],
  ]
  reject({ _ = try repair.plan(encode(conflict)) }, "sidebar.changed")

  let applied = try repair.prepare(confirming: preview.preview)
  let data = try SidebarStore.data(store.read())
  let saved = try backups()
  precondition(saved.count == 1 && data == applied.data && data != bytes)
  let backup = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: saved[0]))
  let attributes = try fm.attributesOfItem(atPath: saved[0].path)
  precondition(backup == before.filter { $0.key != "projectless-thread-ids" })
  precondition(attributes[.posixPermissions] as? Int == 0o600)
  let result = try JSONSerialization.jsonObject(with: data) as! Object
  let registry = result["local-projects"] as! [String: Object]
  let assignments = result["thread-project-assignments"] as! [String: Object]
  let hosts = result["thread-project-membership-host-ids"] as! [String: String]
  let order = result["project-order"] as! [String]
  let map =
    (result["app-server-project-id-by-legacy-project-id-by-host"] as! [String: [String: String]])[
      host]!
  precondition(order.prefix(2) == [existing, "remote"] && order.count == 4 && registry.count == 3)
  precondition((assignments[ids[0]]! as NSDictionary).isEqual(to: protected))
  precondition(
    hosts[ids[1]] == "remote" && assignments[ids[1]] == nil && assignments[ids[2]] == nil)
  for member in repair.members where !ids.prefix(3).contains(member.thread) {
    let key = assignments[member.thread]!["projectId"] as! String
    precondition(hosts[member.thread] == "local" && map[key] == member.project.id)
    precondition(registry[key]?["rootPaths"] as! [String] == member.project.roots)
  }
  let repeated = try repair.prepare(confirming: preview.preview)
  let finalBackups = try backups()
  precondition(
    repeated.preview.count == 0 && repeated.data == data && finalBackups.count == saved.count)
  let after = try api.projects()
  let legacy = try Data(contentsOf: stale)
  precondition(after.count == 3 && legacy == staleBytes)
  var sentinel: OpaquePointer?
  let query = """
    SELECT COUNT(*) FROM settings WHERE
      (scope='global' AND key='pinned-project-ids' AND value='["remote"]')
      OR (scope='elsewhere' AND key='local-projects' AND value='untouched')
    """
  precondition(sqlite3_prepare_v2(db, query, -1, &sentinel, nil) == SQLITE_OK)
  defer { sqlite3_finalize(sentinel) }
  precondition(sqlite3_step(sentinel) == SQLITE_ROW && sqlite3_column_int(sentinel, 0) == 2)
  print(
    "PASS: SQLite sidebar, stale JSON ignored, backup, rollback, preserved choices and idempotence")
}
