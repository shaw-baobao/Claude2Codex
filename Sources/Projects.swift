import CryptoKit
import Foundation

struct CodexProject {
  let id: String
  let name: String
  let roots: [String]

  init(_ value: Object) throws {
    guard let id = value["id"] as? String, !id.isEmpty,
      let name = value["name"] as? String,
      let roots = value["roots"] as? [Object]
    else { throw Problem("error.projects") }
    self.id = id
    self.name = name
    self.roots = try roots.map {
      guard let path = $0["path"] as? String, path.hasPrefix("/") else {
        throw Problem("error.projects")
      }
      return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    }
  }
}

// An absent ID means the project was approved for creation on first successful import.
struct ProjectDestination: Codable, Equatable {
  let root: String
  let name: String
  let id: String?

  func existing(in projects: [CodexProject]) throws -> CodexProject? {
    let matches = projects.filter { $0.roots.contains(root) }
    if let id {
      guard let match = matches.first(where: { $0.id == id }) else {
        throw Problem("error.projectChanged")
      }
      return match
    }
    // A prior batch or an interrupted transfer may have created this project already.
    if matches.isEmpty { return nil }
    guard matches.count == 1, matches[0].name == name else { throw Problem("error.projectChanged") }
    return matches[0]
  }
}

struct ProjectPlan {
  enum Replacement {
    case folder(String)
    case separateWorkspaces
  }
  private let chats: [Chat]
  private let existing: [CodexProject]
  private(set) var replacements: [Project: Replacement]
  let choices: [String: [CodexProject]]
  private(set) var selected: [String: ProjectDestination]
  let missing: Set<String>
  var missingCount: Int {
    chats.filter { missing.contains($0.cwd) && replacements[$0.project] == nil }.count
  }
  var ready: Bool { choices.count == selected.count }

  static func load(_ chats: [Chat], home: URL) throws -> Self {
    let temporaryOnly = chats.allSatisfy { $0.project == .temporary }
    return Self(chats, existing: temporaryOnly ? [] : try Bridge(home: home).projects())
  }

  static func unavailable(_ cwd: String) -> Bool {
    var folder: ObjCBool = false
    return !FileManager.default.fileExists(atPath: cwd, isDirectory: &folder) || !folder.boolValue
  }

  init(
    _ chats: [Chat], existing: [CodexProject], replacements: [Project: Replacement] = [:],
    preserving previous: [String: ProjectDestination] = [:]
  ) {
    self.chats = chats
    self.existing = existing
    var options = [String: [CodexProject]]()
    var destinations = [String: ProjectDestination]()
    let unavailable = Set(chats.map(\.cwd)).filter(Self.unavailable)
    let affected = Set(chats.filter { unavailable.contains($0.cwd) }.map(\.project))
    let live = Set(chats.filter { !unavailable.contains($0.cwd) }.map(\.project))
    let active = replacements.filter { source, choice in
      guard affected.contains(source) else { return false }
      switch choice {
      case .folder(let path):
        return source.root != nil && (!live.contains(source) || source.root == path)
      case .separateWorkspaces:
        return source == .temporary
      }
    }
    self.replacements = active
    let roots = Set(chats.map(\.project)).compactMap { source -> String? in
      if case .folder(let path) = active[source] { return path }
      return source.root
    }
    // A folder repair can change just one root. Reserve names for all unchanged
    // roots before generating a default for any newly chosen folder.
    let retained = previous.filter { roots.contains($0.key) && $0.value.id == nil }
    var names = Set(existing.map(\.name)).union(retained.values.map(\.name))
    for root in Set(roots).sorted() {
      let matches = existing.filter { $0.roots.contains(root) }
      options[root] = matches
      if matches.count > 1 {
        if let choice = previous[root], matches.contains(where: { $0.id == choice.id }) {
          destinations[root] = choice
        }
        continue
      }
      if let match = matches.first {
        destinations[root] = ProjectDestination(root: root, name: match.name, id: match.id)
      } else if let prior = retained[root] {
        destinations[root] = prior
      } else {
        let base = (root as NSString).lastPathComponent
        let parent = ((root as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let label = names.contains(base) ? "\(base) · \(parent)" : base
        var name = label
        var number = 2
        while names.contains(name) {
          name = "\(label) (\(number))"
          number += 1
        }
        names.insert(name)
        destinations[root] = ProjectDestination(root: root, name: name, id: nil)
      }
    }
    choices = options
    selected = destinations
    missing = unavailable
  }

  mutating func choose(_ project: CodexProject, for root: String) {
    guard let match = choices[root]?.first(where: { $0.id == project.id }) else { return }
    selected[root] = ProjectDestination(root: root, name: match.name, id: match.id)
  }

  func proposedName(_ draft: String, for root: String) -> String? {
    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let target = selected[root], target.id == nil, !name.isEmpty,
      !existing.contains(where: { $0.name == name }),
      !selected.contains(where: { $0.key != root && $0.value.name == name })
    else { return nil }
    return name
  }

  mutating func nameNewProject(_ draft: String, for root: String) {
    guard let name = proposedName(draft, for: root) else { return }
    selected[root] = ProjectDestination(root: root, name: name, id: nil)
  }

  func root(for source: Project) -> String? {
    if case .folder(let path) = replacements[source] { return path }
    return source.root
  }

  func usesCopy(_ chat: Chat) -> Bool {
    missing.contains(chat.cwd) && replacements[chat.project] != nil
  }

  mutating func replace(_ source: Project, with choice: Replacement?) {
    var next = replacements
    next[source] = choice
    self = Self(chats, existing: existing, replacements: next, preserving: selected)
  }

  // A fallback is opt-in. Never change the cwd of a conversation with a live folder.
  func directory(for chat: Chat, home: URL) throws -> String {
    guard missing.contains(chat.cwd), let replacement = replacements[chat.project] else {
      return chat.cwd
    }
    guard Self.unavailable(chat.cwd) else { throw Problem("error.projectChanged") }
    switch replacement {
    case .folder(let path):
      guard chat.project != .temporary, !Self.unavailable(path),
        Project(cwd: path).root == path
      else { throw Problem("error.projectChanged") }
      return path
    case .separateWorkspaces:
      guard chat.project == .temporary else { throw Problem("error.projectChanged") }
      let workspace = Batch.base(home).deletingLastPathComponent()
        .appendingPathComponent("Temporary Workspaces").appendingPathComponent(sourceKey(chat.id))
      try FileManager.default.createDirectory(
        at: workspace, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      return workspace.path
    }
  }
}

func sourceKey(_ path: String) -> String {
  SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
}

extension Bridge {
  func projects(pageSize: Int = 100) throws -> [CodexProject] {
    var projects = [CodexProject]()
    var request: Object = ["limit": pageSize]
    var seen = Set<String>()
    while true {
      let page = try call("project/list", request)
      guard let data = page["data"] as? [Object] else { throw Problem("error.projects") }
      projects += try data.map(CodexProject.init)
      if page["nextCursor"] == nil || page["nextCursor"] is NSNull { return projects }
      guard let cursor = page["nextCursor"] as? String, !cursor.isEmpty,
        seen.insert(cursor).inserted
      else { throw Problem("error.projects") }
      request["cursor"] = cursor
    }
  }

  func createProject(root: String, name: String) throws -> CodexProject {
    // Concurrent transfers of the same folder must use the same creation request key.
    let key = sourceKey(root)
    let response = try call(
      "project/create",
      [
        "name": name, "roots": [["path": root]], "idempotencyKey": "claude2codex-\(key)",
      ])
    guard let value = response["project"] as? Object else { throw Problem("error.projects") }
    let project = try CodexProject(value)
    guard project.roots.contains(root) else { throw Problem("error.projectChanged") }
    return project
  }

  func readProjectID(thread: String, cwd: String) throws -> String? {
    let result = try call("thread/read", ["threadId": thread])
    guard let row = result["thread"] as? Object, row["id"] as? String == thread,
      Bridge.sameDirectory(row["cwd"], cwd), let value = row["projectId"]
    else { throw Problem("error.result") }
    if value is NSNull { return nil }
    guard let id = value as? String, !id.isEmpty else { throw Problem("error.result") }
    return id
  }
}

extension Batch {
  // Only act on the exact thread IDs returned by this import. Never move a previously
  // assigned thread or infer its identity from a duplicate title or directory.
  mutating func assignProjects(
    _ api: Bridge, indices: Range<Int>, history: [String: Set<String>]? = nil
  ) throws {
    let pending = indices.filter { records[$0].needsProject }
    guard !pending.isEmpty else { return }
    var projects = try api.projects()
    do {
      for i in pending {
        let record = records[i]
        guard let thread = record.thread, UUID(uuidString: thread) != nil,
          history == nil || history?[sourceKey(record.path)] == [thread],
          let target = record.destination, target.root == Project(cwd: record.cwd).root
        else { throw Problem("error.result") }
        let current = try api.readProjectID(thread: thread, cwd: record.cwd)
        let existing = try target.existing(in: projects)
        if let current, current != existing?.id { throw Problem("error.projectChanged") }
        let project: CodexProject
        if let existing {
          project = existing
        } else {
          project = try api.createProject(root: target.root, name: target.name)
          projects.append(project)
        }
        records[i].destination = ProjectDestination(
          root: target.root, name: project.name, id: project.id)
        if current == nil {
          _ = try api.call("thread/metadata/update", ["threadId": thread, "projectId": project.id])
          guard try api.readProjectID(thread: thread, cwd: record.cwd) == project.id else {
            throw Problem("error.result")
          }
        }
        verifyImport(i, api)
      }
    } catch {
      try save()
      throw error
    }
    try save()
  }

  mutating func retryProjects(_ api: Bridge) throws {
    try assignProjects(api, indices: records.indices, history: api.importedSessions())
  }
}
