import Foundation

// Worktrees share a project with their parent. Chat.cwd stays unchanged for the import.
enum Project: Hashable {
  case folder(String)
  case temporary

  init(cwd: String) {
    if cwd.contains("/Library/Application Support/Claude/scratch-workspaces/") {
      self = .temporary
    } else if let marker = cwd.range(of: "/.claude/worktrees/"),
      marker.lowerBound != cwd.startIndex, marker.upperBound < cwd.endIndex
    {
      self = .folder(String(cwd[..<marker.lowerBound]))
    } else {
      self = .folder(cwd)
    }
  }

  var root: String? {
    guard case .folder(let path) = self else { return nil }
    return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
  }
}

enum ChatKind: Hashable { case task, reminder, command, conversation }

struct Chat: Identifiable, Hashable {
  let id: String
  let cwd: String
  let title: String
  let lastMessage: Date?
  let bytes: Int64
  let category: ChatKind
  let label: String
  let project: Project

  var isWorktree: Bool {
    if case .folder(let root) = project { return root != cwd }
    return false
  }

  init(
    id: String, cwd: String, title: String, lastMessage: Date?, bytes: Int64 = 0,
    preview: String? = nil
  ) {
    self.id = id
    self.cwd = cwd
    self.title = title
    self.lastMessage = lastMessage
    self.bytes = bytes
    project = Project(cwd: cwd)
    let text = (preview ?? title).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    if text.hasPrefix("<scheduled-task") {
      category = .task
      if let match = text.firstMatch(of: #/\bname=["']([^"']+)["']/#) {
        label = String(match.1)
      } else {
        label = ""
      }
    } else if text.hasPrefix("<system-reminder") {
      category = .reminder
      label = ""
    } else if text.hasPrefix("<command-name") {
      category = .command
      label = ""
    } else {
      category = .conversation
      label = text
    }
  }

  // Strip only recognized wrappers. Leave user-written HTML and code alone.
  static func displayText(_ raw: String) -> String? {
    var text = raw[...]
    while true {
      text = text.drop(while: { $0.isWhitespace })
      if text.isEmpty { return nil }
      if text.hasPrefix("<system-reminder>") {
        guard let end = text.range(of: "</system-reminder>") else { return nil }
        text = text[end.upperBound...]
      } else if text.hasPrefix("<command-name>") {
        guard let start = text.range(of: "<command-args>"),
          let end = text[start.upperBound...].range(of: "</command-args>")
        else { return nil }
        text = text[start.upperBound..<end.lowerBound]
      } else if let tag = text.prefixMatch(of: #/<pasted_content(?:\s[^>]*)?>/#) {
        text = text[tag.range.upperBound...]
        if let end = text.range(of: "</pasted_content>") {
          let after = text[end.upperBound...].drop(while: { $0.isWhitespace })
          text = after.isEmpty ? text[..<end.lowerBound] : after
        }
      } else {
        return String(text.prefix(160))
      }
    }
  }

  var item: Object { ["path": id, "cwd": cwd, "title": title] }

  static func newestFirst(_ a: Chat, _ b: Chat) -> Bool {
    byMessageTime(a, b, descending: true)
  }

  static func byMessageTime(_ a: Chat, _ b: Chat, descending: Bool) -> Bool {
    if a.lastMessage == b.lastMessage { return a.id < b.id }
    guard let left = a.lastMessage else { return false }
    guard let right = b.lastMessage else { return true }
    return descending ? left > right : left < right
  }
}

struct ChatGroup: Identifiable {
  struct Key: Hashable {
    let project: Project
    let category: ChatKind
    let label: String
  }
  let id: Key
  let chats: [Chat]
  var bytes: Int64 { chats.bytes }
  static func groups(_ chats: [Chat]) -> [ChatGroup] {
    Dictionary(grouping: chats) { Key(project: $0.project, category: $0.category, label: $0.label) }
      .map { ChatGroup(id: $0.key, chats: $0.value.sorted(by: Chat.newestFirst)) }
      .sorted { Chat.newestFirst($0.chats[0], $1.chats[0]) }
  }
  func latestOnly(_ selection: inout Set<String>) {
    guard let latest = chats.first, latest.lastMessage != nil else { return }
    selection.subtract(chats.map(\.id))
    selection.insert(latest.id)
  }
}

struct ProjectSection: Identifiable {
  let id: Project
  let chats: [Chat]
  let groups: [ChatGroup]

  static func sections(_ chats: [Chat]) -> [ProjectSection] {
    Dictionary(grouping: chats, by: \.project).map { project, rows in
      ProjectSection(
        id: project, chats: rows.sorted(by: Chat.newestFirst), groups: ChatGroup.groups(rows))
    }.sorted {
      if $0.id == .temporary { return false }
      if $1.id == .temporary { return true }
      return Chat.newestFirst($0.chats[0], $1.chats[0])
    }
  }
}

// Flatten expanded nodes so each List element has one row and one stable identity.
enum ConversationRow: Identifiable {
  case section(ProjectSection)
  case group(ChatGroup)
  case chat(Chat, nested: Bool)

  enum ID: Hashable {
    case project(Project)
    case group(ChatGroup.Key)
    case chat(String)
  }

  var id: ID {
    switch self {
    case .section(let section): return .project(section.id)
    case .group(let group): return .group(group.id)
    case .chat(let chat, _): return .chat(chat.id)
    }
  }

  static func rows(
    _ sections: [ProjectSection], expanded: Set<Project>, openGroups: Set<ChatGroup.Key>,
    sort: SortField = .lastMessage, descending: Bool = true
  ) -> [ConversationRow] {
    // Display sorting never changes the group's most recent conversation.
    func ordered(_ lhs: [Chat], _ rhs: [Chat]) -> Bool {
      if sort == .size, lhs.bytes != rhs.bytes {
        return descending ? lhs.bytes > rhs.bytes : lhs.bytes < rhs.bytes
      }
      return Chat.byMessageTime(lhs[0], rhs[0], descending: descending)
    }
    var result = [ConversationRow]()
    let projects = sections.sorted { a, b in
      if a.id == .temporary { return false }
      if b.id == .temporary { return true }
      return ordered(a.chats, b.chats)
    }
    for section in projects {
      result.append(.section(section))
      guard expanded.contains(section.id) else { continue }
      for group in section.groups.sorted(by: { ordered($0.chats, $1.chats) }) {
        if group.chats.count == 1 {
          result.append(.chat(group.chats[0], nested: false))
        } else {
          result.append(.group(group))
          if openGroups.contains(group.id) {
            let sorted = group.chats.sorted { a, b in
              if sort == .size, a.bytes != b.bytes {
                return descending ? a.bytes > b.bytes : a.bytes < b.bytes
              }
              return Chat.byMessageTime(a, b, descending: descending)
            }
            result += sorted.map { .chat($0, nested: true) }
          }
        }
      }
    }
    return result
  }
}
