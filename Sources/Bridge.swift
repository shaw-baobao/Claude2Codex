import Foundation

typealias Object = [String: Any]
struct Problem: LocalizedError {
  let text: String
  init(_ text: String) { self.text = text }
  var errorDescription: String? { text }
}
final class Bridge {
  let process = Process(), input = Pipe(), output = Pipe()
  var buffer = Data()
  var sequence = 0
  let home: URL
  static var desktopService: URL? {
    #if INTEGRATION_TESTS
      // Hosted runners supply a pinned test service without installing a desktop app.
      if let path = ProcessInfo.processInfo.environment["CLAUDE2CODEX_TEST_SERVICE"] {
        return URL(fileURLWithPath: path)
      }
    #endif
    let candidates = ["ChatGPT", "Codex"].flatMap { name in
      let base = "/Applications/\(name).app/Contents/Resources/"
      return [
        base + "codex-cli/CodexCLI.app/Contents/MacOS/codex", base + "codex",
        base + "codex-cli/bin/codex",
      ]
    }
    return candidates.first(where: FileManager.default.isExecutableFile).map {
      URL(fileURLWithPath: $0)
    }
  }
  static var desktopURL: URL? {
    guard let path = desktopService?.path, let end = path.range(of: ".app/") else { return nil }
    return URL(fileURLWithPath: String(path[..<end.lowerBound]) + ".app")
  }
  init(home: URL = FileManager.default.homeDirectoryForCurrentUser, sourceHome: URL? = nil) throws {
    let env = ProcessInfo.processInfo.environment
    self.home = home
    guard let path = Self.desktopService?.path else { throw Problem("error.install") }
    var e = env
    let source = sourceHome ?? home
    e["HOME"] = source.path
    e["CLAUDE_CONFIG_DIR"] = source.appendingPathComponent(".claude").path
    let target = home.appendingPathComponent(".codex")
    e["CODEX_HOME"] = target.path
    process.environment = e
    process.currentDirectoryURL = source
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = ["app-server"]
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    do {
      let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      let hello = try call(
        "initialize",
        [
          "clientInfo": ["name": "Claude2Codex", "version": version ?? "0.0.0"],
          "capabilities": ["experimentalApi": true],
        ])
      guard let actual = hello["codexHome"] as? String,
        URL(fileURLWithPath: actual).resolvingSymlinksInPath().path
          == target.resolvingSymlinksInPath().path
      else { throw Problem("error.home") }
      try send(["method": "initialized"])
    } catch {
      process.terminate()
      throw error
    }
  }
  deinit {
    try? input.fileHandleForWriting.close()
    if process.isRunning { process.terminate() }
  }
  func send(_ obj: Object) throws {
    var bytes = try JSONSerialization.data(withJSONObject: obj)
    bytes.append(10)
    try input.fileHandleForWriting.write(contentsOf: bytes)
  }
  func next() throws -> Object {
    var offset = buffer.startIndex
    while true {
      if let end = buffer[offset...].firstIndex(of: 10) {
        let line = buffer[..<end]
        buffer.removeSubrange(...end)
        guard let obj = try JSONSerialization.jsonObject(with: line) as? Object else {
          throw Problem("error.response")
        }
        return obj
      }
      let length = buffer.count
      var descriptor = pollfd(
        fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
      guard poll(&descriptor, 1, 120000) > 0 else { throw Problem("error.timeout") }
      let chunk = output.fileHandleForReading.availableData
      guard !chunk.isEmpty else { throw Problem("error.exit") }
      buffer.append(chunk)
      offset = buffer.startIndex + length
    }
  }
  func call(_ method: String, _ params: Object? = nil) throws -> Object {
    sequence += 1
    var request: Object = ["id": sequence, "method": method]
    request["params"] = params
    try send(request)
    var job: String?
    while true {
      let obj = try next()
      if obj["id"] as? Int == sequence {
        guard let result = obj["result"] as? Object else {
          throw Problem("error.refused")
        }
        if method != "externalAgentConfig/import" { return result }
        guard let id = result["importId"] as? String else { throw Problem("error.id") }
        job = id
      } else if let job, obj["method"] as? String == "externalAgentConfig/import/completed",
        let data = obj["params"] as? Object, data["importId"] as? String == job
      {
        return data
      }
    }
  }
  // Foundation only shortens these macOS paths while a file exists. Codex can
  // still report the full path in its history after a recovery copy is gone.
  // Keep this lexical so we never equate arbitrary symlinks during verification.
  private static func localPath(_ path: String) -> String {
    if path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/")
      || path == "/private/var" || path == "/private/tmp"
    {
      return String(path.dropFirst("/private".count))
    }
    return path
  }
  static func importSource(_ row: Object) -> String? {
    guard let path = row["source"] as? String, path.hasPrefix("/") else { return nil }
    return localPath(URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL.path)
  }
  static func sameDirectory(_ value: Any?, _ expected: String) -> Bool {
    guard let path = value as? String else { return false }
    return path == expected || localPath(path) == localPath(expected)
  }
  func migrate(_ chats: [Chat]) throws -> [Object] {
    let entry: Object = [
      "itemType": "SESSIONS", "description": "Claude Code",
      "details": ["sessions": chats.map(\.item)],
    ]
    let result = try call("externalAgentConfig/import", ["migrationItems": [entry]])
    guard let rows = result["itemTypeResults"] as? [Object],
      let sessions = rows.first(where: { $0["itemType"] as? String == "SESSIONS" }),
      let ok = sessions["successes"] as? [Object], let failures = sessions["failures"] as? [Object]
    else { throw Problem("error.result") }
    return ok + failures.map { ["source": $0["source"] as? String ?? "", "failed": true] }
  }
}

struct Record: Codable {
  let path: String
  let cwd: String
  var thread: String?
  var status: String
  var destination: ProjectDestination?
  var originalCwd: String?
  var datesRestored: Bool?
  var needsProject: Bool { status == "projectPending" && thread != nil && destination != nil }
}
struct Batch {
  let folder: URL
  var records = [Record]()
  var manifest: URL { folder.appendingPathComponent("results.json") }
  static func base(_ home: URL) -> URL {
    home.appendingPathComponent("Library/Application Support/Claude2Codex/Batches")
  }
  init(home: URL) throws {
    folder = Self.base(home).appendingPathComponent(
      "\(Int(Date().timeIntervalSince1970))-\(UUID())")
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }
  init(folder: URL) throws {
    self.folder = folder
    records = try JSONDecoder().decode(
      [Record].self, from: Data(contentsOf: folder.appendingPathComponent("results.json")))
  }
  mutating func save() throws {
    try JSONEncoder().encode(records).write(to: manifest, options: .atomic)
  }
  mutating func run(
    _ chats: [Chat], _ api: Bridge, plan: ProjectPlan,
    shouldStop: () -> Bool = { false }, progress: (Int) -> Void
  ) throws {
    guard records.isEmpty, plan.ready,
      Set(chats.compactMap { plan.root(for: $0.project) }) == Set(plan.selected.keys)
    else {
      throw Problem("error.projects")
    }
    if !plan.selected.isEmpty {
      let current = try api.projects()
      for target in plan.selected.values { _ = try target.existing(in: current) }
    }
    let previous = try api.importedSessions()
    var destinations = plan.selected
    var start = 0
    while start < chats.count {
      if shouldStop() { return }
      let copies = plan.usesCopy(chats[start])
      let group = Array(chats[start...].prefix(10).prefix { plan.usesCopy($0) == copies })
      for chat in group {
        guard Catalog(home: api.home).valid(chat.id) else { throw Problem("error.source") }
        try FileManager.default.copyItem(
          at: URL(fileURLWithPath: chat.id),
          to: folder.appendingPathComponent("\(records.count).jsonl"))
        let duplicate = previous[sourceKey(chat.id)] != nil
        let cwd = duplicate ? chat.cwd : try plan.directory(for: chat, home: api.home)
        records.append(
          Record(
            path: chat.id, cwd: cwd, status: duplicate ? "skipped" : "pending",
            destination: plan.root(for: chat.project).flatMap { destinations[$0] },
            originalCwd: cwd == chat.cwd ? nil : chat.cwd))
      }
      try save()
      let rows: [Object]
      if copies {
        rows = try migrateCopies(group, startingAt: start, home: api.home)
      } else {
        let pending = group.enumerated().compactMap { offset, chat in
          records[start + offset].status == "pending" ? chat : nil
        }
        rows = pending.isEmpty ? [] : try api.migrate(pending)
      }
      for i in start..<records.count where records[i].status == "pending" {
        guard let row = rows.first(where: { Bridge.importSource($0) == records[i].path }) else {
          if ProjectPlan.unavailable(records[i].cwd) {
            records[i].status = "missingFolder"
          } else {
            records[i].status =
              rows.contains(where: { $0["failed"] as? Bool == true }) ? "unknown" : "skipped"
          }
          continue
        }
        guard let id = row["target"] as? String, UUID(uuidString: id) != nil else {
          records[i].status = "failed"
          continue
        }
        records[i].thread = id
        records[i].status = records[i].destination == nil ? "unverified" : "projectPending"
      }
      try save()
      let indices = start..<records.count
      for i in indices where records[i].status == "unverified" {
        guard let id = records[i].thread else { continue }
        do {
          guard try api.readProjectID(thread: id, cwd: records[i].cwd) == nil else { continue }
          verifyImport(i, api)
        } catch { continue }
      }
      if indices.contains(where: { records[$0].thread != nil && records[$0].destination == nil }) {
        try save()
      }
      try assignProjects(api, indices: indices)
      for i in indices {
        if let target = records[i].destination, target.id != nil {
          destinations[target.root] = target
        }
      }
      progress(records.count)
      start = records.count
    }
  }
  mutating func archive(_ api: Bridge) throws {
    for i in records.indices where records[i].status != "archived" {
      guard let id = records[i].thread else { continue }
      _ = try api.call("thread/archive", ["threadId": id])
      records[i].status = "archived"
      try save()
    }
  }
}

struct Catalog {
  let home: URL
  var root: URL { home.appendingPathComponent(".claude/projects").standardizedFileURL }
  func valid(_ path: String) -> Bool {
    let file = URL(fileURLWithPath: path)
    return file.resolvingSymlinksInPath().path == path && file.pathExtension == "jsonl"
      && file.deletingLastPathComponent().deletingLastPathComponent().path == root.path
      && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  }

  func preview(_ url: URL) -> Chat? {
    guard valid(url.path), let stream = fopen(url.path, "r") else { return nil }
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer {
      free(line)
      fclose(stream)
    }
    var info = stat()
    guard fstat(fileno(stream), &info) == 0 else { return nil }
    let bytes = info.st_size
    var source: (cwd: String, title: String)?
    func chat(_ preview: String?) -> Chat? {
      guard let source else { return nil }
      return Chat(
        id: url.path, cwd: source.cwd, title: source.title,
        lastMessage: Transcript.lastMessageDate(in: fileno(stream), length: bytes),
        bytes: bytes, preview: preview)
    }
    while true {
      let size = getline(&line, &capacity, stream)
      guard size > 0, let line else { return chat(nil) }
      guard
        let row = try? JSONSerialization.jsonObject(
          with: Data(bytesNoCopy: line, count: size, deallocator: .none)) as? Object,
        row["type"] as? String == "user", row["isMeta"] as? Bool != true,
        let cwd = row["cwd"] as? String, cwd.hasPrefix("/"),
        let message = row["message"] as? Object
      else { continue }
      for block in Transcript.textBlocks(message) where !block.isEmpty {
        if source == nil { source = (cwd, String(block.prefix(160))) }
        if let clean = Chat.displayText(block) { return chat(clean) }
      }
    }
  }
  func scan() throws -> ([Chat], Int) {
    let fm = FileManager.default
    var files = [URL]()
    guard fm.fileExists(atPath: root.path) else { return ([], 0) }
    for entry in try fm.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
    {
      let dir = entry.standardizedFileURL
      guard dir.resolvingSymlinksInPath().path == dir.path,
        (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      else { continue }
      files += try fm.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: [.isRegularFileKey]
      ).filter { $0.pathExtension == "jsonl" }.map(\.standardizedFileURL)
    }
    let rows = files.compactMap { url in
      autoreleasepool { preview(url) }
    }.sorted(by: Chat.newestFirst)
    return (rows, files.count - rows.count)
  }
}
