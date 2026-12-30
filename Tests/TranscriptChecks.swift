import Foundation

func checkTranscriptTimes(_ home: URL) throws {
  let catalog = Catalog(home: home)
  let fm = FileManager.default
  let directory = catalog.root.appendingPathComponent("time-fixtures")
  try fm.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: directory) }

  func entry(_ role: String, _ stamp: String, _ content: Any) -> Object {
    ["type": role, "timestamp": stamp, "cwd": "/sample", "message": ["content": content]]
  }
  func preview(_ name: String, _ records: [Object], modified: Date, tail: String = "") throws
    -> Chat
  {
    let file = directory.appendingPathComponent(name + ".jsonl")
    var data = Data()
    for row in records {
      if !data.isEmpty { data.append(contentsOf: [13, 10]) }
      data.append(try JSONSerialization.data(withJSONObject: row))
    }
    data.append(Data(tail.utf8))
    try data.write(to: file)
    try fm.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
    guard let chat = catalog.preview(file) else { preconditionFailure("Missing preview") }
    let after = try Data(contentsOf: file)
    precondition(data == after)
    return chat
  }

  let first = entry("user", "2026-12-25T10:09:40Z", "A repeated prompt")
  let answer = entry(
    "assistant", "2026-12-25T20:52:07.123+08:00",
    [
      ["type": "thinking", "thinking": "not a message"],
      ["type": "text", "text": String(repeating: "回答", count: 10_000)],
    ])
  let newer = "2026-12-28T05:01:25.987Z"
  var error = entry("assistant", newer, "expired")
  error["isApiErrorMessage"] = true
  var meta = entry("user", newer, "metadata")
  meta["isMeta"] = true
  let records: [Object] = [
    first, answer, error, meta,
    entry("assistant", newer, [["type": "tool_use", "name": "Read"]]),
    entry("user", newer, [["type": "tool_result", "content": "some output"]]),
    entry("user", newer, "<system-reminder>Updated</system-reminder>"),
    entry("system", newer, "shutdown"), entry("assistant", "not a time", "incomplete"),
    ["type": "api-request-route"], ["type": "cost-state", "timestamp": newer],
  ]
  let latest = try preview(
    "new", records, modified: Date(timeIntervalSince1970: 1),
    tail: "\r\n\n{\"type\":\"user\"")
  let expected = try Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    .parse("2026-12-25T12:52:07.123Z")
  let range = Transcript.dates(in: URL(fileURLWithPath: latest.id))
  precondition(range?.upperBound == expected)
  precondition(abs(latest.lastMessage!.timeIntervalSince(expected)) < 0.001)

  let older = try preview("old", [first], modified: Date())
  let unknown = try preview("unknown", [entry("user", "", "A repeated prompt")], modified: Date())
  let userDate = try Date.ISO8601FormatStyle().parse("2026-12-25T10:09:40Z")
  precondition(range?.lowerBound == userDate)
  precondition(Transcript.dates(in: URL(fileURLWithPath: unknown.id)) == nil)
  precondition(older.lastMessage == userDate && unknown.lastMessage == nil)
  let chats = [older, unknown, latest]
  let group = ChatGroup.groups(chats)[0]
  precondition(group.chats == [latest, older, unknown])
  var chosen: Set<String> = [older.id, unknown.id, "unrelated"]
  group.latestOnly(&chosen)
  precondition(chosen == [latest.id, "unrelated"])
  ChatGroup.groups([unknown])[0].latestOnly(&chosen)
  precondition(chosen == [latest.id, "unrelated"])
  let sections = ProjectSection.sections(chats)
  precondition(sections[0].chats.first == latest)
  let ascending = ConversationRow.rows(
    sections, expanded: [latest.project], openGroups: [group.id], descending: false)
  precondition(
    ascending.suffix(3).map(\.id) == [.chat(older.id), .chat(latest.id), .chat(unknown.id)])
  print(
    "PASS: transcript timestamps, split Unicode lines, shutdown records, missing dates and latest selection"
  )
}

// The Codex service and Foundation use different spellings for macOS temporary directories.
func checkSourcePaths(sample: Chat) throws {
  for base in ["/var", "/tmp"] {
    precondition(Bridge.sameDirectory(base, "/private" + base))
    precondition(Bridge.sameDirectory("/private" + base + "/project", base + "/project"))
    precondition(!Bridge.sameDirectory(base + "/project", "/private" + base + "/other"))
    precondition(!Bridge.sameDirectory(base + "2/project", "/private" + base + "2/project"))
    let removed = base + "/\(UUID().uuidString)/.claude/projects/sample/chat.jsonl"
    precondition(Bridge.importSource(["source": "/private" + removed]) == removed)
  }
  precondition(!Bridge.sameDirectory("/Users/test", "/private/Users/test"))
  try checkSourcePaths(sample: sample, under: FileManager.default.temporaryDirectory)
  try checkSourcePaths(sample: sample, under: URL(fileURLWithPath: "/tmp", isDirectory: true))
  print("PASS: macOS path aliases, symlink exclusion, verified imports and repeat results")
}

private func checkSourcePaths(sample: Chat, under base: URL) throws {
  let fm = FileManager.default
  let home = base.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(
    at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? fm.removeItem(at: home) }
  let catalog = Catalog(home: home)
  let directory = catalog.root.appendingPathComponent("sample")
  try fm.createDirectory(at: directory, withIntermediateDirectories: true)
  try fm.createDirectory(
    at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
  let original = URL(fileURLWithPath: sample.id)
  let source = directory.appendingPathComponent(original.lastPathComponent)
  try fm.copyItem(at: original, to: source)
  try fm.createSymbolicLink(
    at: directory.appendingPathComponent("link.jsonl"), withDestinationURL: source)
  let (chats, skipped) = try catalog.scan()
  precondition(chats.count == 1 && skipped == 1 && chats[0].id == source.path)
  let api = try Bridge(home: home)
  let plan = try ProjectPlan.load(chats, home: home)
  var first = try Batch(home: home)
  try first.run(chats, api, plan: plan) { _ in }
  precondition(first.records.first?.status == "verified")
  precondition(first.records.first?.datesRestored == true)
  let history = try api.importedSessions().keys
  precondition(history.contains(sourceKey(chats[0].id)))
  var second = try Batch(home: home)
  try second.run(chats, api, plan: try ProjectPlan.load(chats, home: home)) { _ in }
  precondition(Summary(second.records).allSkipped && !Summary(first.records).allSkipped)
}
