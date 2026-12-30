import Foundation

if CommandLine.arguments.count == 2 {
  try checkInstallation(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
  exit(0)
}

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
  case 4:
    cwd = home.appendingPathComponent("another/project-0")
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
let api = try Bridge(home: home)
let chats = try Catalog(home: home).scan().0
print("Detected", chats.count)
precondition(chats.count == 12)
let sections = ProjectSection.sections(chats)
precondition(sections.count == 4 && sections.last?.id == .temporary)
precondition(sections.last?.chats.count == 2 && chats.filter(\.isWorktree).count == 2)
precondition(
  sections.first { $0.id == .folder(home.appendingPathComponent("project-0").path) }?.chats.count
    == 5)
precondition(chats.allSatisfy { $0.item["cwd"] as? String == $0.cwd })
let mainRoot = home.appendingPathComponent("project-0").path
let otherRoot = home.appendingPathComponent("another/project-0").path
let newRoot = home.appendingPathComponent("project-1").path
let mainProject = try api.createProject(root: mainRoot, name: "project-0")
var plan = try ProjectPlan.load(chats, home: home)
precondition(plan.ready && plan.selected.count == 3 && plan.missing.isEmpty)
precondition(plan.selected[mainRoot]?.id == mainProject.id)
precondition(
  plan.selected[otherRoot]?.id == nil && plan.selected[otherRoot]?.name != mainProject.name)
precondition(plan.selected[newRoot]?.name == "project-1")
let originalPlan = plan.selected
plan.nameNewProject("Renamed", for: mainRoot)
plan.nameNewProject("   \n  ", for: newRoot)
plan.nameNewProject(mainProject.name, for: newRoot)
plan.nameNewProject(originalPlan[otherRoot]!.name, for: newRoot)
precondition(plan.selected == originalPlan)
let enteredName = "Studio · 视频"
plan.nameNewProject("  \(enteredName)  ", for: newRoot)
precondition(plan.selected[newRoot]?.name == enteredName && plan.selected[newRoot]?.id == nil)
let cancelled = try ProjectPlan.load(chats, home: home)
precondition(cancelled.selected == originalPlan)
let beforeImport = try api.projects()
precondition(beforeImport.count == 1)
let shared = try CodexProject([
  "id": "shared", "name": "Team", "roots": [["path": "/other"], ["path": mainRoot + "/"]],
])
var ambiguous = ProjectPlan(chats, existing: [shared, mainProject])
precondition(!ambiguous.ready && ambiguous.selected[mainRoot] == nil)
ambiguous.choose(shared, for: mainRoot)
precondition(ambiguous.ready && ambiguous.selected[mainRoot]?.id == shared.id)
let missingChild = Chat(
  id: "gone", cwd: newRoot + "/.claude/worktrees/gone", title: "Gone", lastMessage: nil)
var repairing = ProjectPlan(chats + [missingChild], existing: [shared, mainProject])
repairing.choose(shared, for: mainRoot)
repairing.nameNewProject(enteredName, for: newRoot)
repairing.replace(missingChild.project, with: .folder(newRoot))
precondition(repairing.ready && repairing.missingCount == 0 && repairing.usesCopy(missingChild))
precondition(repairing.selected[mainRoot]?.id == shared.id)
precondition(repairing.selected[newRoot]?.name == enteredName)
repairing.replace(missingChild.project, with: nil)
precondition(repairing.missingCount == 1 && repairing.selected[newRoot]?.name == enteredName)
print("PASS: draft names, cancellation, collisions, folder recovery and shared roots")
let secondary = ProjectPlan(chats.filter { $0.cwd == mainRoot }, existing: [shared])
precondition(secondary.selected[mainRoot]?.id == shared.id)
let missing = home.appendingPathComponent("gone").path
let offline = ProjectPlan(
  [Chat(id: "missing", cwd: missing, title: "", lastMessage: .distantPast)], existing: [])
precondition(
  offline.missing.contains(missing) && offline.missingCount == 1 && !fm.fileExists(atPath: missing))
print("PASS: read-only project preview, exact roots, shared folders and disambiguation")
var batch = try Batch(home: home)
try batch.run(chats, api, plan: plan) { print("Processed", $0) }
precondition(batch.records.allSatisfy { $0.status == "verified" })
precondition(batch.records.allSatisfy { $0.datesRestored == true })
let checkAPI = try Bridge(home: home)
let savedProjects = try checkAPI.projects(pageSize: 1)
precondition(savedProjects.count == 3 && Set(savedProjects.map(\.name)).count == 3)
precondition(savedProjects.first(where: { $0.roots.contains(mainRoot) })?.id == mainProject.id)
precondition(savedProjects.filter { $0.roots.contains(newRoot) }.map(\.name) == [enteredName])
precondition(
  batch.records.filter { $0.cwd == newRoot }.allSatisfy { $0.destination?.name == enteredName })
let byRoot = Dictionary(uniqueKeysWithValues: savedProjects.map { ($0.roots[0], $0.id) })
precondition(byRoot[otherRoot] != nil && byRoot[otherRoot] != mainProject.id)
for (i, r) in batch.records.enumerated() {
  precondition(
    fm.contentsEqual(
      atPath: r.path, andPath: batch.folder.appendingPathComponent("\(i).jsonl").path))
  let t = try api.call("thread/read", ["threadId": r.thread!, "includeTurns": true])
  let body = String(decoding: try JSONSerialization.data(withJSONObject: t), as: UTF8.self)
  precondition(body.contains("Hello user") && body.contains("Hello assistant"))
  let original = chats[i]
  let assigned = try checkAPI.readProjectID(thread: r.thread!, cwd: original.cwd)
  if let root = original.project.root {
    precondition(assigned != nil && assigned == byRoot[root] && r.destination?.id == assigned)
    if original.isWorktree { precondition(assigned == mainProject.id) }
  } else {
    precondition(assigned == nil && r.destination == nil)
  }
  precondition((t["thread"] as? Object)?["cwd"] as? String == original.cwd)
  precondition(body.contains(original.title))
}
for section in sections {
  let filter: Any = section.id.root.flatMap { byRoot[$0] as Any? } ?? NSNull()
  let listed = try checkAPI.call("thread/list", ["projectId": filter, "sourceKinds": ["vscode"]])
  let ids = (listed["data"] as! [Object]).compactMap { $0["id"] as? String }
  let expected = batch.records.filter { Project(cwd: $0.cwd) == section.id }.compactMap(\.thread)
  precondition(Set(ids) == Set(expected))
}
print(
  "PASS: independent Codex readback by project, worktree cwd, separate names and temporary chats")
try checkSidebar(batch, checkAPI, mainProject)
let member = batch.records.firstIndex { $0.cwd == mainRoot }!
let memberID = batch.records[member].thread!
let oldReport = try JSONDecoder().decode(
  Record.self,
  from: Data(
    #"{"path":"/old","cwd":"/old","status":"verified"}"#.utf8))
precondition(oldReport.destination == nil && !oldReport.needsProject)
batch.records[member].status = "projectPending"
try batch.save()
var interrupted = try Batch(folder: batch.folder)
precondition(Summary(interrupted.records).pendingProjects == 1)
_ = try api.call("thread/metadata/update", ["threadId": memberID, "projectId": byRoot[otherRoot]!])
do {
  try interrupted.retryProjects(api)
  preconditionFailure("Must not move a chat that the user has already assigned elsewhere")
} catch let issue as Problem { precondition(issue.text == "error.projectChanged") }
let unchanged = try api.readProjectID(thread: memberID, cwd: mainRoot)
precondition(unchanged == byRoot[otherRoot])
_ = try api.call("thread/metadata/update", ["threadId": memberID, "projectId": ""])
try interrupted.retryProjects(api)
let repaired = try api.readProjectID(thread: memberID, cwd: mainRoot)
precondition(repaired == mainProject.id && interrupted.records[member].status == "verified")
let stillSame = try api.projects()
precondition(stillSame.count == savedProjects.count)
var stale = try Batch(home: home)
do {
  try stale.run([chats[member]], api, plan: secondary) { _ in }
  preconditionFailure("A stale project choice must stop before import")
} catch let issue as Problem { precondition(issue.text == "error.projectChanged") }
precondition(stale.records.isEmpty)
print("PASS: retry without reimporting, previous reports, stale plans and manual assignments")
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
    lastMessage: Date(timeIntervalSince1970: Double(n)))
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
let distinct = paths.map { Chat(id: $0, cwd: $0, title: "Same name", lastMessage: .distantPast) }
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
precondition(fallback?.category == .reminder)
print("PASS: skip wrappers across blocks and messages, keep source cwd and fallback")
try checkTranscriptTimes(home)
try checkSourcePaths(sample: chats[0])
precondition(Chat.displayText("<pasted_content type=\"text\">原文</pasted_content>") == "原文")
precondition(Chat.displayText("<pasted_content_example>原文") == "<pasted_content_example>原文")

let library = Library()
library.load((samples, 0))
precondition(library.scheduled == 2 && library.rows.count == 2)
library.scope = .tasks
precondition(library.visible.count == 2 && library.rows.count == 2)
library.toggle(library.visible)
library.scope = .conversations
precondition(library.visible.count == 4 && library.chosen.count == 2)
library.query = "HELLO"
precondition(library.visible.count == 3)
library.toggle(library.visible)
let review = Review(chats: library.chosen, visible: library.visible, free: nil)
precondition(review.hidden == 2 && review.chats.count == 5 && review.chats.tasks == 2)
library.scope = .selected
library.query = ""
library.latest(groups[2])
precondition(library.selected == ["0", "1", "3", "5"] && library.visible.count == 4)
library.load(([samples[0]], 0))
precondition(library.selected == ["0"] && library.visible.count == 1)
library.update([])
precondition(library.rows.isEmpty)
let capacity = Review(chats: chats, visible: chats, free: 0)
precondition(capacity.insufficient && capacity.bytes > 0 && capacity.hidden == 0)
let small = Chat(id: "small", cwd: "/project", title: "1", lastMessage: .distantFuture, bytes: 10)
let large = Chat(id: "large", cwd: "/project", title: "2", lastMessage: .distantPast, bytes: 90)
library.scope = .project(.folder("/project"))
library.load(([small, large], 0))
library.scope = .project(.folder("/project"))
library.setSort(.size)
precondition(
  library.rows.map(\.id) == [.project(.folder("/project")), .chat("large"), .chat("small")])
library.setSort(.size)
precondition(
  library.rows.map(\.id) == [.project(.folder("/project")), .chat("small"), .chat("large")])
let records = ["verified", "skipped", "failed", "unverified", "archived", "pending"].map {
  Record(path: "", cwd: "", status: $0)
}
let summary = Summary(records, requested: 9)
precondition(
  summary.verified == 1 && summary.skipped == 1 && summary.uncertain == 3 && summary.archived == 1
    && summary.remaining == 3 && summary.total == 9)
print("PASS: filters, hidden selections, sorting, storage check and partial reports")

let resources = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources")
func translations(_ language: Language) throws -> [String: String] {
  let path = resources.appendingPathComponent(language.rawValue + ".lproj/Localizable.strings")
  return try PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil)
    as! [String: String]
}
let english = try translations(.english)
let expectedTitles: [Language: String] = [
  .english: "All Conversations", .simplified: "全部对话", .traditional: "所有對話", .japanese: "すべての会話",
]
for language in Language.allCases where language != .system {
  let t = L10n(language, resources: resources)
  let values = try translations(language)
  precondition(Set(english.keys) == Set(values.keys))
  precondition(t("all") == expectedTitles[language])
  for (key, base) in english {
    let value = values[key]!
    precondition(
      !value.isEmpty
        && value.components(separatedBy: "%@").count == base.components(separatedBy: "%@").count)
    precondition(t(key) == value)
  }
  precondition(!t.count(42).contains("%@") && t.count(42).contains("42"))
  let one = Review(chats: [small], visible: [small], free: nil)
  let scheduled = Review(chats: groups[2].chats, visible: [], free: nil)
  precondition(t.reviewSummary(one) == t("review.summary", t.count(1), t.size(one.bytes)))
  precondition(t.reviewSummary(scheduled).hasSuffix(t("tasks")))
  precondition(t.reviewSummary(review).contains(t.number(2)))
  precondition(t.label(samples[0]) == samples[0].label)
  precondition(t.label(samples[4]) == values["reminder"])
  precondition(t.error(Problem("error.exit")) == values["error.exit"])
}
print(
  "PASS: four language bundles, \(english.count) keys per language, format markers and fallback labels"
)

var partial = try Batch(home: home)
var processed = 0
try partial.run(
  chats, api, plan: plan, shouldStop: { processed >= 10 }, progress: { processed = $0 })
precondition(processed == 10 && partial.records.count == 10)
precondition(Summary(partial.records, requested: chats.count).remaining == 2)
print("PASS: stop at the next batch boundary")

// The service silently omits conversations whose original folder no longer exists.
func mockConversation(_ cwd: String) throws -> Chat {
  let lostID = UUID().uuidString.lowercased()
  let lostSource = projects.appendingPathComponent("test-0/\(lostID).jsonl")
  let lostLines = try ["user", "assistant"].map { role -> String in
    let data: Object = [
      "sessionId": lostID, "timestamp": "2024-02-21T01:01:01Z", "type": role,
      "uuid": UUID().uuidString, "cwd": cwd,
      "message": ["role": role, "content": "Test \(role) in \(cwd)"],
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
  }
  try (lostLines.joined(separator: "\n") + "\n").write(
    to: lostSource, atomically: true, encoding: .utf8)
  return Catalog(home: home).preview(lostSource)!
}
let lost = try mockConversation(missing)
var missingBatch = try Batch(home: home)
try missingBatch.run([lost], api, plan: offline) { _ in }
let afterMissing = try api.projects()
precondition(afterMissing.count == 3 && !fm.fileExists(atPath: missing))
precondition(
  Summary(missingBatch.records).missingFolder == 1 && Summary(missingBatch.records).skipped == 0)
try fm.createDirectory(atPath: missing, withIntermediateDirectories: true)
var restored = try Batch(home: home)
try restored.run([lost], api, plan: offline) { _ in }
let afterRestore = try api.projects()
precondition(afterRestore.count == 4 && restored.records.first?.status == "verified")
print("PASS: missing working folder reported, no empty project, successful import after restore")

let goneWorktree = try mockConversation(mainRoot + "/.claude/worktrees/gone")
let moved = try mockConversation(home.appendingPathComponent("old-project").path)
let goneScratch = try mockConversation(
  home.appendingPathComponent(
    "Library/Application Support/Claude/scratch-workspaces/demo/extra"
  ).path)
let intact = try mockConversation(mainRoot)
let alternatives = [goneWorktree, moved, goneScratch, intact]
var recovery = try ProjectPlan.load(alternatives, home: home)
precondition(recovery.missingCount == 3)
recovery.replace(goneWorktree.project, with: .folder(mainRoot))
recovery.replace(moved.project, with: .folder(newRoot))
recovery.replace(goneScratch.project, with: .separateWorkspaces)
precondition(recovery.missingCount == 0 && recovery.ready && !recovery.usesCopy(intact))
let originals = try alternatives.map { try Data(contentsOf: URL(fileURLWithPath: $0.id)) }
var recovered = try Batch(home: home)
try recovered.run(alternatives, api, plan: recovery) { _ in }
precondition(recovered.records.allSatisfy { $0.status == "verified" })
precondition(
  recovered.records[0].destination?.id == mainProject.id && recovered.records[0].cwd == mainRoot)
precondition(
  recovered.records[1].destination?.id == byRoot[newRoot] && recovered.records[1].cwd == newRoot)
precondition(
  recovered.records[2].destination == nil
    && recovered.records[2].cwd.contains("Temporary Workspaces"))
precondition(recovered.records[3].originalCwd == nil)
for i in alternatives.indices {
  let record = recovered.records[i]
  let source = try Data(contentsOf: URL(fileURLWithPath: record.path))
  let backup = try Data(contentsOf: recovered.folder.appendingPathComponent("\(i).jsonl"))
  precondition(source == originals[i] && source == backup)
  let t = try api.call("thread/read", ["threadId": record.thread!, "includeTurns": true])
  let body = String(
    decoding: try JSONSerialization.data(withJSONObject: t, options: [.withoutEscapingSlashes]),
    as: UTF8.self)
  precondition(body.contains("Test user in " + alternatives[i].cwd))
  if i < 3 { precondition(record.originalCwd == alternatives[i].cwd) }
}
let leftover = try fm.contentsOfDirectory(atPath: recovered.folder.path)
precondition(!leftover.contains(where: { $0.hasPrefix("Recovery-") }))
var retried = try Batch(home: home)
try retried.run(alternatives, api, plan: recovery) { _ in }
precondition(Summary(retried.records).skipped == 4)
try fm.createDirectory(atPath: goneWorktree.cwd, withIntermediateDirectories: true)
let nowLive = try ProjectPlan.load([goneWorktree], home: home)
var restoredOriginal = try Batch(home: home)
try restoredOriginal.run([goneWorktree], api, plan: nowLive) { _ in }
precondition(Summary(restoredOriginal.records).skipped == 1)
print(
  "PASS: opted-in folder recovery, original/backup integrity and deduplication after restoring folders"
)

// Stop after a real batch. Re-opening the review must reuse the exact project
// and its user-entered name, even when the starting folder has a different name.
let resumeRoot = home.appendingPathComponent("resume-source").path
try fm.createDirectory(atPath: resumeRoot, withIntermediateDirectories: true)
let fresh = try (0..<12).map { _ in try mockConversation(resumeRoot) }
var startPlan = try ProjectPlan.load(fresh, home: home)
let resumeName = "Resumed project"
startPlan.nameNewProject(resumeName, for: resumeRoot)
var firstPart = try Batch(home: home)
var doneCount = 0
try firstPart.run(
  fresh, api, plan: startPlan, shouldStop: { doneCount >= 10 }, progress: { doneCount = $0 })
precondition(doneCount == 10 && Summary(firstPart.records).verified == 10)
let nextPlan = try ProjectPlan.load(fresh, home: home)
let assigned = nextPlan.selected[resumeRoot]!
precondition(assigned.id != nil && assigned.name == resumeName)
var secondPart = try Batch(home: home)
try secondPart.run(fresh, api, plan: nextPlan) { _ in }
let resumed = Summary(secondPart.records)
precondition(resumed.verified == 2 && resumed.skipped == 10 && resumed.pendingDates == 0)
let inProject = try checkAPI.call(
  "thread/list", ["projectId": assigned.id!, "sourceKinds": ["vscode"]])
precondition((inProject["data"] as? [Object])?.count == fresh.count)
let matching = try checkAPI.projects().filter { $0.roots.contains(resumeRoot) }
precondition(matching.count == 1 && matching.first?.name == resumeName)
print("PASS: stop and resume a named project without duplicate threads or projects")

try checkImportDates()
