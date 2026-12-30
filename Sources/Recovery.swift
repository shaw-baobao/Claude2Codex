import Foundation

extension Bridge {
  // Codex deduplicates by source file path. A relocated copy and a restored original
  // have different paths, so recognize both using the original path's stable key.
  func importedSessions() throws -> [String: Set<String>] {
    let result = try call("externalAgentConfig/import/readHistories")
    guard let history = result["data"] as? [Object] else { throw Problem("error.history") }
    let batches = Batch.base(home).standardizedFileURL.path + "/"
    var imports = [String: Set<String>]()
    for entry in history {
      guard let successes = entry["successes"] as? [Object] else { throw Problem("error.history") }
      for row in successes where row["itemType"] as? String == "SESSIONS" {
        guard let path = Self.importSource(row), let id = row["target"] as? String,
          UUID(uuidString: id) != nil
        else { continue }
        let key = path.hasPrefix(batches) && path.contains("/.claude/projects/")
          ? URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
          : sourceKey(path)
        imports[key, default: []].insert(id)
      }
    }
    return imports
  }
}

extension Batch {
  // The desktop service reads cwd from the transcript. Use a short-lived, separate
  // source home and the original CODEX_HOME. The backup remains byte-for-byte intact.
  func migrateCopies(_ chats: [Chat], startingAt start: Int, home: URL) throws -> [Object] {
    let source = folder.appendingPathComponent("Recovery-\(UUID())")
    let fm = FileManager.default
    try fm.createDirectory(
      at: source, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: source) }
    var copies = [Chat]()
    var originalPaths = [String: String]()
    for (offset, chat) in chats.enumerated() {
      let index = start + offset
      let record = records[index]
      guard record.status == "pending" else { continue }
      let dir = source.appendingPathComponent(".claude/projects").appendingPathComponent(
        sourceKey(chat.id))
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let copy = dir.appendingPathComponent(URL(fileURLWithPath: chat.id).lastPathComponent)
      try Self.relocate(
        folder.appendingPathComponent("\(index).jsonl"), to: copy,
        original: chat.cwd, replacement: record.cwd)
      copies.append(
        Chat(id: copy.path, cwd: record.cwd, title: chat.title, lastMessage: chat.lastMessage))
      originalPaths[copy.standardizedFileURL.path] = chat.id
    }
    if copies.isEmpty { return [] }
    let api = try Bridge(home: home, sourceHome: source)
    return try api.migrate(copies).map { row in
      var resolved = row
      if let path = Bridge.importSource(row), let original = originalPaths[path] {
        resolved["source"] = original
      }
      return resolved
    }
  }

  private static func relocate(_ input: URL, to copy: URL, original: String, replacement: String)
    throws
  {
    guard let stream = fopen(input.path, "r") else { throw Problem("error.source") }
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer {
      free(line)
      fclose(stream)
    }
    try Data().write(to: copy, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: copy)
    defer { try? output.close() }
    var changed = false
    while true {
      let size = getline(&line, &capacity, stream)
      guard size > 0, let line else { break }
      try autoreleasepool {
        let data = Data(bytesNoCopy: line, count: size, deallocator: .none)
        if var row = try? JSONSerialization.jsonObject(with: data) as? Object,
          row["cwd"] as? String == original
        {
          row["cwd"] = replacement
          var encoded = try JSONSerialization.data(withJSONObject: row)
          encoded.append(10)
          try output.write(contentsOf: encoded)
          changed = true
        } else {
          try output.write(contentsOf: data)
        }
      }
    }
    guard changed, ferror(stream) == 0 else { throw Problem("error.source") }
  }
}
