import Foundation
import SQLite3

// Local desktop project metadata only. Never touch the conversation store,
// app preferences in other scopes, or the migration progress flags.
final class SidebarStore {
  typealias Rows = [String: String]
  private static let fields: Set<String> = [
    SidebarRepair.localKey, SidebarRepair.mapKey, SidebarRepair.orderKey,
    SidebarRepair.assignmentKey, SidebarRepair.hostKey, "projectless-thread-ids",
  ]
  private static let busy = Problem("sidebar.busy")
  private let db: OpaquePointer
  private let file: URL
  private let inode: ino_t

  init(_ file: URL, writable: Bool) throws {
    var info = stat()
    var connection: OpaquePointer?
    let access = writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
    guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_nlink == 1, info.st_uid == geteuid(), info.st_size > 0,
      sqlite3_open_v2(file.path, &connection, access | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
      let handle = connection
    else {
      sqlite3_close(connection)
      throw SidebarRepair.incompatible
    }
    db = handle
    self.file = file
    inode = info.st_ino
    sqlite3_busy_timeout(db, 500)
    try exec("PRAGMA trusted_schema=OFF")
    try checkSchema()
  }

  deinit { sqlite3_close(db) }

  private func exec(_ sql: String) throws {
    let code = sqlite3_exec(db, sql, nil, nil, nil)
    guard code == SQLITE_OK else { throw Self.issue(code) }
  }

  private static func issue(_ code: Int32) -> Problem {
    code == SQLITE_BUSY || code == SQLITE_LOCKED ? busy : SidebarRepair.incompatible
  }

  private func prepare(_ sql: String) throws -> OpaquePointer {
    var result: OpaquePointer?
    let code = sqlite3_prepare_v2(db, sql, -1, &result, nil)
    guard code == SQLITE_OK, let result else { throw Self.issue(code) }
    return result
  }

  private func checkSchema() throws {
    var info = stat()
    guard lstat(file.path, &info) == 0, info.st_ino == inode, info.st_nlink == 1 else {
      throw SidebarRepair.changed
    }
    let stmt = try prepare(
      """
      SELECT 1 FROM pragma_user_version WHERE user_version=1
        AND EXISTS (SELECT 1 FROM sqlite_schema WHERE type='table' AND name='settings')
        AND NOT EXISTS (SELECT 1 FROM sqlite_schema WHERE type='trigger' AND tbl_name='settings')
        AND (SELECT group_concat(name, ',') FROM pragma_table_info('settings'))='scope,key,value'
      """)
    defer { sqlite3_finalize(stmt) }
    let code = sqlite3_step(stmt)
    guard code == SQLITE_ROW else { throw Self.issue(code) }
  }

  func read() throws -> Rows {
    let names = Self.fields.sorted().map { "'\($0)'" }.joined(separator: ",")
    let stmt = try prepare(
      "SELECT key,value FROM settings WHERE scope='global' AND key IN (\(names))")
    defer { sqlite3_finalize(stmt) }
    var result = Rows()
    while true {
      let code = sqlite3_step(stmt)
      if code == SQLITE_DONE { break }
      guard code == SQLITE_ROW, sqlite3_column_type(stmt, 1) == SQLITE_TEXT,
        let name = sqlite3_column_text(stmt, 0), let value = sqlite3_column_text(stmt, 1),
        sqlite3_column_bytes(stmt, 1) <= 64 * 1024 * 1024
      else { throw Self.issue(code) }
      let bytes = Data(bytes: value, count: Int(sqlite3_column_bytes(stmt, 1)))
      guard let text = String(data: bytes, encoding: .utf8),
        result.updateValue(text, forKey: String(cString: name)) == nil
      else { throw SidebarRepair.incompatible }
    }
    guard Set(result.keys) == Self.fields else { throw SidebarRepair.incompatible }
    return result
  }

  static func data(_ rows: Rows) throws -> Data {
    let values = try rows.mapValues { try JSONSerialization.jsonObject(with: Data($0.utf8)) }
    return try JSONSerialization.data(
      withJSONObject: values, options: [.withoutEscapingSlashes, .sortedKeys])
  }

  // Take and verify a private backup before acquiring the write lock. Refuse
  // stale reads, then compare every row again and read back before committing.
  func commit(_ original: Rows, edited: Data, backup: (Data) throws -> Void) throws {
    guard let state = try JSONSerialization.jsonObject(with: edited) as? Object,
      Set(state.keys) == Self.fields, Set(original.keys) == Self.fields
    else { throw SidebarRepair.incompatible }
    var after = original
    var before = Rows()
    for (key, raw) in original {
      let current = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? NSObject
      guard let target = state[key], let current else { throw SidebarRepair.incompatible }
      if current.isEqual(target) { continue }
      guard key != "projectless-thread-ids" else { throw SidebarRepair.changed }
      let bytes = try JSONSerialization.data(
        withJSONObject: target, options: [.withoutEscapingSlashes, .sortedKeys])
      before[key] = raw
      after[key] = String(decoding: bytes, as: UTF8.self)
    }
    guard !before.isEmpty else { throw SidebarRepair.changed }
    try backup(try JSONEncoder().encode(before))
    try exec("BEGIN IMMEDIATE")
    var committed = false
    defer { if !committed { try? exec("ROLLBACK") } }
    try checkSchema()
    guard try read() == original else { throw SidebarRepair.changed }
    for (key, old) in before {
      guard let new = after[key] else { throw SidebarRepair.changed }
      let stmt = try prepare(
        "UPDATE settings SET value=?1 WHERE scope='global' AND key=?2 AND value=?3")
      defer { sqlite3_finalize(stmt) }
      for (offset, value) in [new, key, old].enumerated() {
        let result = sqlite3_bind_text(
          stmt, Int32(offset + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard result == SQLITE_OK else { throw Self.issue(result) }
      }
      let code = sqlite3_step(stmt)
      guard code == SQLITE_DONE else { throw Self.issue(code) }
      guard sqlite3_changes(db) == 1 else { throw SidebarRepair.changed }
    }
    guard try read() == after else { throw SidebarRepair.changed }
    try exec("COMMIT")
    committed = true
  }
}
