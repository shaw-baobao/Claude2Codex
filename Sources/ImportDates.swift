import Foundation
import SQLite3

extension Batch {
  mutating func verifyImport(_ index: Int, _ api: Bridge) {
    records[index].status = "verified"
    // Never turn a successful import into a failed one or retry the import to fix dates.
    records[index].datesRestored = restoreDates(index, api)
  }

  private func restoreDates(_ index: Int, _ api: Bridge) -> Bool {
    let copy = folder.appendingPathComponent("\(index).jsonl")
    guard let dates = Transcript.dates(in: copy) else { return false }
    do {
      let target = try ImportDates(records[index], api: api)
      try target.restore(dates, backup: folder.appendingPathComponent("\(index).dates.json"))
      return true
    } catch { return false }
  }

  // History can outlive both the original file and the original Codex project. Recheck
  // the exact source → thread mapping, including imports from relocated copies.
  mutating func restoreDates(_ api: Bridge) throws -> Int {
    let history = try api.importedSessions()
    var count = 0
    for i in records.indices where records[i].status == "verified" {
      let record = records[i]
      let matched = record.thread.map { history[sourceKey(record.path)] == [$0] } ?? false
      let restored = matched && autoreleasepool { restoreDates(i, api) }
      records[i].datesRestored = restored
      if restored { count += 1 }
    }
    try save()
    return count
  }
}

// Codex lists unfiltered chats from the rollout's session metadata and modification
// date. Project lists use the state index instead. Do not rename rollouts or change
// any message, turn, item offset, project, sidebar setting or import history.
private struct ImportDates {
  let id: String
  let path: String
  let cwd: String
  let project: String?
  let home: URL
  let created: Int64
  let updated: Int64
  static let invalid = Problem("error.result")

  init(_ record: Record, api: Bridge) throws {
    guard record.status == "verified", let id = record.thread, UUID(uuidString: id) != nil
    else { throw Self.invalid }
    let result = try api.call(
      "thread/list",
      [
        "includedThreadIds": [id], "useStateDbOnly": true, "sourceKinds": ["vscode"],
        "modelProviders": [], "limit": 1,
      ])
    let home = api.home.appendingPathComponent(".codex").standardizedFileURL
    guard let rows = result["data"] as? [Object], rows.count == 1, let row = rows.first,
      row["id"] as? String == id, Bridge.sameDirectory(row["cwd"], record.cwd),
      (row["projectId"] as? String) == record.destination?.id,
      let path = row["path"] as? String, path.hasSuffix("-\(id).jsonl"),
      let created = row["createdAt"] as? Int64, let updated = row["updatedAt"] as? Int64
    else { throw Self.invalid }
    let file = URL(fileURLWithPath: path)
    let localPath = file.standardizedFileURL.path
    guard localPath.hasPrefix(home.path + "/sessions/"),
      file.resolvingSymlinksInPath().path == localPath,
      Bridge.sameDirectory(path, localPath)
    else { throw Self.invalid }
    self.id = id
    self.path = path
    self.cwd = record.cwd
    self.project = record.destination?.id
    self.home = home
    self.created = created
    self.updated = updated
  }

  struct Original: Codable {
    let thread: String
    let timestamp: String
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let createdAtMs: Int64?
    let updatedAtMs: Int64?
  }

  func restore(_ dates: ClosedRange<Date>, backup: URL) throws {
    let fd = open(path, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw Self.invalid }
    defer { close(fd) }
    var info = stat()
    guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &info) == 0,
      info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
      info.st_uid == geteuid(), info.st_size > 0
    else { throw Self.invalid }
    let size = info.st_size
    func read(_ offset: Int64, _ count: Int) throws -> Data {
      var bytes = Data(count: count)
      let n = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, count, offset) }
      guard n == count else { throw Self.invalid }
      return bytes
    }
    let tail = min(Int(size), 65536)
    guard importedTail(try read(size - Int64(tail), tail)) else { throw Self.invalid }
    let head = try read(0, min(Int(size), 256 * 1024)).prefix(while: { $0 != 10 })
    guard let row = try JSONSerialization.jsonObject(with: head) as? Object,
      row["type"] as? String == "session_meta", let meta = row["payload"] as? Object,
      meta["id"] as? String == id, Bridge.sameDirectory(meta["cwd"], cwd),
      meta["originator"] as? String == "Claude2Codex", meta["source"] as? String == "vscode",
      let stamp = meta["timestamp"] as? String, stamp.utf8.count == 24,
      let payload = head.range(of: Data("\"payload\":{".utf8)),
      let field = head.range(
        of: Data("\"timestamp\":\"\(stamp)\"".utf8),
        in: payload.upperBound..<head.endIndex)
    else { throw Self.invalid }

    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let replacement = formatter.string(from: dates.lowerBound)
    let offset = Int64(field.upperBound - 1 - stamp.utf8.count)
    let start = Int64((dates.lowerBound.timeIntervalSince1970 * 1000).rounded())
    let end = Int64((dates.upperBound.timeIntervalSince1970 * 1000).rounded())
    guard start > 0, formatter.date(from: stamp) != nil,
      replacement.utf8.count == stamp.utf8.count
    else { throw Self.invalid }
    let modified = timespec(tv_sec: Int(end / 1000), tv_nsec: Int(end % 1000) * 1_000_000)

    func current() throws -> (Int, Int) {
      var now = stat()
      var file = stat()
      guard fstat(fd, &now) == 0, now.st_size == size, now.st_nlink == 1,
        lstat(path, &file) == 0, now.st_dev == file.st_dev, now.st_ino == file.st_ino
      else { throw Self.invalid }
      return (now.st_mtimespec.tv_sec, now.st_mtimespec.tv_nsec)
    }
    func writeStamp(_ string: String) throws {
      let bytes = Data(string.utf8)
      let n = bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, offset) }
      guard n == bytes.count, try read(offset, n) == bytes else { throw Self.invalid }
    }
    var changed = false
    do {
      try syncIndex(start, end) { prior in
        let old = (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec)
        let new = (modified.tv_sec, modified.tv_nsec)
        let changeFile = stamp != replacement || old != new
        guard try current() == old else { throw Self.invalid }
        if !changeFile && prior == nil { return }
        let original = Original(
          thread: id, timestamp: stamp, modifiedSeconds: info.st_mtimespec.tv_sec,
          modifiedNanoseconds: info.st_mtimespec.tv_nsec, createdAtMs: prior?.0,
          updatedAtMs: prior?.1)
        // A later first-open repair must not overwrite the initial import's backup.
        let log =
          FileManager.default.fileExists(atPath: backup.path)
          ? backup.deletingPathExtension().appendingPathExtension("\(UUID()).json") : backup
        try JSONEncoder().encode(original).write(to: log, options: .withoutOverwriting)
        guard try current() == old else { throw Self.invalid }
        if !changeFile { return }
        changed = true
        if stamp != replacement {
          try writeStamp(replacement)
          _ = try current()
        }
        guard futimens(fd, [info.st_atimespec, modified]) == 0, try current() == new
        else { throw Self.invalid }
      }
    } catch {
      if changed, (try? current()) != nil {
        if stamp != replacement { try writeStamp(stamp) }
        _ = futimens(fd, [info.st_atimespec, info.st_mtimespec])
      }
      throw error
    }
  }

  // Opening a chat can append settings. A reply, a new turn, an unknown record
  // or an incomplete write after the import marker must never be backdated.
  private func importedTail(_ data: Data) -> Bool {
    var turn: String?
    for line in data.split(separator: 10).reversed() {
      guard let row = try? JSONSerialization.jsonObject(with: line) as? Object,
        row["type"] as? String == "event_msg", let payload = row["payload"] as? Object
      else { return false }
      switch payload["type"] as? String {
      case "thread_settings_applied" where turn == nil:
        guard payload["thread_id"] as? String == id else { return false }
      case "task_complete" where turn == nil:
        turn = payload["turn_id"] as? String
        guard turn?.hasPrefix("external-import-turn-") == true else { return false }
      case "token_count" where turn != nil: continue
      case "agent_message" where turn != nil:
        return payload["message"] as? String == "<EXTERNAL SESSION IMPORTED>"
      case "item_completed" where turn != nil:
        guard payload["thread_id"] as? String == id, payload["turn_id"] as? String == turn,
          let item = payload["item"] as? Object, item["type"] as? String == "AgentMessage",
          let content = item["content"] as? [Object], content.count == 1
        else { return false }
        return content[0]["text"] as? String == "<EXTERNAL SESSION IMPORTED>"
      default: return false
      }
    }
    return false
  }

  // The importer normally indexes the correct seconds already. Keep Codex's
  // millisecond tie-breakers. A later settings write can replace those dates.
  // No app-server method accepts dates, so restrict repairs to the known schema,
  // a matching active row and a short transaction that includes the file update.
  private func syncIndex(_ start: Int64, _ end: Int64, apply: ((Int64, Int64)?) throws -> Void)
    throws
  {
    if created == start / 1000 && updated == end / 1000 { return try apply(nil) }
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    let file = home.appendingPathComponent("state_5.sqlite").path
    // SQLite's NOFOLLOW also rejects the macOS /var and /tmp aliases.
    let physical = file.hasPrefix("/var/") || file.hasPrefix("/tmp/") ? "/private" + file : file
    var info = stat()
    guard lstat(physical, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_nlink == 1, info.st_uid == geteuid(),
      sqlite3_open_v2(physical, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        == SQLITE_OK,
      sqlite3_busy_timeout(db, 500) == SQLITE_OK,
      sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK
    else { throw Self.invalid }
    var committed = false
    defer { if !committed { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) } }
    func prepare(_ sql: String) throws -> OpaquePointer {
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
        throw Self.invalid
      }
      guard
        sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
          == SQLITE_OK
      else {
        sqlite3_finalize(stmt)
        throw Self.invalid
      }
      return stmt
    }
    func indexedDates() throws -> (Int64, Int64) {
      let row = try prepare(
        """
        SELECT rollout_path, cwd, project_id, created_at, updated_at, created_at_ms, updated_at_ms
        FROM threads WHERE id = ?1 AND archived = 0 AND source = 'vscode'
        """)
      defer { sqlite3_finalize(row) }
      func text(_ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
      }
      guard sqlite3_step(row) == SQLITE_ROW, text(0) == path, Bridge.sameDirectory(text(1), cwd),
        text(2) == project,
        sqlite3_column_int64(row, 3) == sqlite3_column_int64(row, 5) / 1000,
        sqlite3_column_int64(row, 4) == sqlite3_column_int64(row, 6) / 1000
      else { throw Self.invalid }
      return (sqlite3_column_int64(row, 5), sqlite3_column_int64(row, 6))
    }
    let prior = try indexedDates()
    guard prior.0 / 1000 == created, prior.1 / 1000 == updated else { throw Self.invalid }
    let stmt = try prepare(
      """
      UPDATE threads SET created_at = ?2, created_at_ms = ?3, updated_at = ?4, updated_at_ms = ?5
      WHERE id = ?1 AND archived = 0
      """)
    defer { sqlite3_finalize(stmt) }
    for (i, value) in [start / 1000, start, end / 1000, end].enumerated() {
      guard sqlite3_bind_int64(stmt, Int32(i + 2), value) == SQLITE_OK else { throw Self.invalid }
    }
    guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1,
      try indexedDates() == (start, end)
    else { throw Self.invalid }
    try apply(prior)
    guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw Self.invalid }
    committed = true
  }
}
