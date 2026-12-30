import Foundation
import SQLite3

// Some desktop versions still use a local project list alongside app-server's
// project IDs. Only fill omissions for previously verified imports, on demand.
struct SidebarRepair {
  struct Member {
    let thread: String
    let project: CodexProject
    let root: String
  }

  struct Preview: Equatable {
    let count: Int
    let names: [String]
    let selection: String
  }

  struct Plan {
    let preview: Preview
    let data: Data
  }

  static let incompatible = Problem("sidebar.unsupported")
  static let changed = Problem("sidebar.changed")
  static let localKey = "local-projects"
  static let mapKey = "app-server-project-id-by-legacy-project-id-by-host"
  static let assignmentKey = "thread-project-assignments"
  static let hostKey = "thread-project-membership-host-ids"
  static let orderKey = "project-order"
  let home: URL
  let batch: Batch
  let members: [Member]
  var codex: URL { home.appendingPathComponent(".codex") }
  static func database(in home: URL) -> URL {
    home.appendingPathComponent(".codex/.codex-global-state.sqlite")
  }
  var file: URL { Self.database(in: home) }

  init(batch: Batch, api: Bridge) throws {
    home = api.home.standardizedFileURL
    self.batch = batch
    let history = try api.importedSessions()
    let projects = try api.projects()
    var candidates = [String: Record]()
    for row in batch.records where row.status == "verified" && row.destination?.id != nil {
      guard let id = row.thread, UUID(uuidString: id) != nil,
        history[sourceKey(row.path)] == [id], candidates.updateValue(row, forKey: id) == nil
      else { throw Self.changed }
    }

    // Restrict the read to these exact active IDs. Archived, removed or moved
    // conversations must never be pulled back into a project by a repair.
    var verified = [Member]()
    let ids = Array(candidates.keys).sorted()
    let validRoots = Set(candidates.values.compactMap { $0.destination?.root })
      .filter { !ProjectPlan.unavailable($0) }
    for i in stride(from: 0, to: ids.count, by: 100) {
      let group = Array(ids[i..<min(i + 100, ids.count)])
      let page = try api.call(
        "thread/list",
        [
          "includedThreadIds": group, "limit": 100, "useStateDbOnly": true, "archived": false,
          "sourceKinds": ["vscode"], "modelProviders": [],
        ])
      guard let rows = page["data"] as? [Object],
        page["nextCursor"] == nil || page["nextCursor"] is NSNull
      else { throw Self.changed }
      for thread in rows {
        guard let id = thread["id"] as? String, group.contains(id),
          let record = candidates.removeValue(forKey: id), let destination = record.destination,
          thread["projectId"] as? String == destination.id,
          Bridge.sameDirectory(thread["cwd"], record.cwd),
          let project = projects.first(where: { $0.id == destination.id }),
          project.roots.contains(destination.root), validRoots.contains(destination.root)
        else { throw Self.changed }
        verified.append(Member(thread: id, project: project, root: destination.root))
      }
    }
    guard candidates.isEmpty, !verified.isEmpty else { throw Self.changed }
    members = verified
  }

  // The desktop uses the original creation key as the legacy ID. Only recreate
  // a missing entry if our own creation key still maps to this exact project.
  private func newEntry(_ member: Member) throws -> (String, Object) {
    let project = member.project
    guard project.roots == [member.root] else { throw Self.changed }
    let key = "claude2codex-" + sourceKey(member.root)
    let dbPath = codex.appendingPathComponent("state_5.sqlite")
    var db: OpaquePointer?
    var stmt: OpaquePointer?
    defer {
      sqlite3_finalize(stmt)
      sqlite3_close(db)
    }
    let sql = """
      SELECT p.created_at_ms, p.updated_at_ms FROM projects p
      JOIN project_idempotency_keys k ON p.id = k.project_id
      WHERE k.key = ?1 AND p.id = ?2 AND p.name = ?3
      """
    guard
      sqlite3_open_v2(dbPath.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil)
        == SQLITE_OK,
      sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK
    else { throw Self.incompatible }
    for (index, value) in [key, project.id, project.name].enumerated() {
      guard
        sqlite3_bind_text(
          stmt, Int32(index + 1), value, -1,
          unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
      else { throw Self.incompatible }
    }
    guard sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_int64(stmt, 0) > 0,
      sqlite3_column_int64(stmt, 1) > 0
    else { throw Self.changed }
    return (
      key,
      [
        "id": key, "name": project.name, "rootPaths": project.roots,
        "createdAt": sqlite3_column_int64(stmt, 0), "updatedAt": sqlite3_column_int64(stmt, 1),
      ]
    )
  }

  func plan(_ original: Data) throws -> Plan {
    let host = "local:" + codex.path
    guard var state = try? JSONSerialization.jsonObject(with: original) as? Object,
      var local = state[Self.localKey] as? [String: Object],
      var mapping = state[Self.mapKey] as? [String: [String: String]],
      var aliases = mapping[host], !aliases.isEmpty,
      var order = state[Self.orderKey] as? [String],
      var assignments = state[Self.assignmentKey] as? [String: Object],
      var hosts = state[Self.hostKey] as? [String: String],
      let removed = state["projectless-thread-ids"] as? [String],
      local.allSatisfy({ $0.value["id"] as? String == $0.key && $0.value["rootPaths"] is [String] })
    else { throw Self.incompatible }
    let excluded = Set(removed)
    var chatsToAdd = Object()
    var names = [String]()
    let groups = Dictionary(grouping: members, by: { $0.project.id })
    for id in groups.keys.sorted() {
      guard let group = groups[id], let member = group.first else { throw Self.changed }
      let pending = group.filter {
        assignments[$0.thread] == nil && !excluded.contains($0.thread)
          && (hosts[$0.thread] == nil || hosts[$0.thread] == "local")
      }
      if pending.isEmpty { continue }
      let matches = aliases.keys.filter { aliases[$0] == id }
      let key: String
      if let existing = matches.first {
        guard matches.count == 1, order.contains(existing),
          let paths = local[existing]?["rootPaths"] as? [String],
          group.allSatisfy({ paths.contains($0.root) })
        else { throw Self.changed }
        key = existing
      } else {
        let (created, entry) = try newEntry(member)
        guard aliases[created] == nil, local[created] == nil, !order.contains(created),
          !local.values.contains(where: {
            ($0["rootPaths"] as? [String])?.contains(member.root) == true
              || $0["name"] as? String == member.project.name
          })
        else { throw Self.changed }
        key = created
        local[key] = entry
        aliases[key] = id
        order.append(key)
      }
      names.append(member.project.name)
      for item in pending {
        let entry = ["projectId": key, "projectKind": "local"]
        assignments[item.thread] = entry
        chatsToAdd[item.thread] = entry
        if hosts[item.thread] == nil {
          hosts[item.thread] = "local"
        }
      }
    }
    if chatsToAdd.isEmpty {
      return Plan(preview: Preview(count: 0, names: [], selection: ""), data: original)
    }
    mapping[host] = aliases
    state[Self.mapKey] = mapping
    state[Self.localKey] = local
    state[Self.orderKey] = order
    state[Self.assignmentKey] = assignments
    state[Self.hostKey] = hosts
    let edited = try JSONSerialization.data(
      withJSONObject: state, options: [.withoutEscapingSlashes, .sortedKeys])
    guard let actual = try JSONSerialization.jsonObject(with: edited) as? NSDictionary,
      actual.isEqual(to: state)
    else { throw Self.incompatible }
    let scope = try JSONSerialization.data(withJSONObject: chatsToAdd, options: .sortedKeys)
    let selection = sourceKey(String(decoding: scope, as: UTF8.self))
    return Plan(
      preview: Preview(count: chatsToAdd.count, names: names.sorted(), selection: selection),
      data: edited)
  }
}

extension SidebarRepair {
  private static func writePrivate(_ data: Data, to url: URL) throws {
    let fd = open(url.path, O_CREAT | O_WRONLY | O_CLOEXEC | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Self.changed }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: data)
      try handle.synchronize()
      try handle.close()
      guard try Data(contentsOf: url) == data else { throw Self.changed }
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }

  // Read only the six sidebar values. The obsolete JSON file may still exist
  // long after the desktop switched to SQLite. Never fall back to that file.
  func prepare(confirming approved: Preview? = nil) throws -> Plan {
    let parent = Batch.base(home).standardizedFileURL
    let folder = batch.folder.standardizedFileURL
    var dir = stat()
    guard folder.deletingLastPathComponent().path == parent.path,
      folder.resolvingSymlinksInPath().path == folder.path,
      codex.resolvingSymlinksInPath().path == codex.path,
      lstat(folder.path, &dir) == 0, dir.st_mode & S_IFMT == S_IFDIR,
      dir.st_uid == geteuid(), dir.st_mode & 0o077 == 0
    else { throw Self.changed }
    let store = try SidebarStore(file, writable: approved != nil)
    let original = try store.read()
    let plan = try plan(SidebarStore.data(original))
    guard let approved, plan.preview.count > 0 else { return plan }
    guard plan.preview == approved else { throw Self.changed }
    let backup = folder.appendingPathComponent("Sidebar-\(UUID().uuidString).json")
    try store.commit(original, edited: plan.data) { try Self.writePrivate($0, to: backup) }
    return plan
  }
}
