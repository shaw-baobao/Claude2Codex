import Foundation

// Project grouping is for browsing only. The importer always receives the recorded cwd.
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

  var name: String {
    switch self {
    case .temporary: return "Claude 临时对话"
    case .folder(let path): return (path as NSString).lastPathComponent
    }
  }

  var detail: String {
    switch self {
    case .temporary: return "来自 Claude 自动创建的临时工作区"
    case .folder(let path): return (path as NSString).abbreviatingWithTildeInPath
    }
  }
}

struct Chat: Identifiable, Hashable {
  let id: String
  let cwd: String
  let title: String
  let modified: Date
  let category: String
  let label: String
  let project: Project

  var isWorktree: Bool {
    if case .folder(let root) = project { return root != cwd }
    return false
  }

  init(id: String, cwd: String, title: String, modified: Date, preview: String? = nil) {
    self.id = id
    self.cwd = cwd
    self.title = title
    self.modified = modified
    project = Project(cwd: cwd)
    let text = (preview ?? title).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    if text.hasPrefix("<scheduled-task") {
      category = "定时任务"
      if let match = text.firstMatch(of: #/\bname=["']([^"']+)["']/#) {
        label = String(match.1)
      } else {
        label = "未命名定时任务"
      }
    } else if text.hasPrefix("<system-reminder") {
      category = "系统提醒"
      label = "系统提醒"
    } else if text.hasPrefix("<command-name") {
      category = "命令"
      label = "Claude 命令"
    } else {
      category = "对话"
      label = text.isEmpty ? "未命名对话" : text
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
    a.modified == b.modified ? a.id < b.id : a.modified > b.modified
  }
}

struct ChatGroup: Identifiable {
  struct Key: Hashable {
    let project: Project
    let category: String
    let label: String
  }
  let id: Key
  let chats: [Chat]
  static func groups(_ chats: [Chat]) -> [ChatGroup] {
    Dictionary(grouping: chats) { Key(project: $0.project, category: $0.category, label: $0.label) }
      .map { ChatGroup(id: $0.key, chats: $0.value.sorted(by: Chat.newestFirst)) }
      .sorted { Chat.newestFirst($0.chats[0], $1.chats[0]) }
  }
  func latestOnly(_ selection: inout Set<String>) {
    selection.subtract(chats.map(\.id))
    selection.insert(chats[0].id)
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
    _ sections: [ProjectSection], expanded: Set<Project>, openGroups: Set<ChatGroup.Key>
  ) -> [ConversationRow] {
    var result = [ConversationRow]()
    for section in sections {
      result.append(.section(section))
      guard expanded.contains(section.id) else { continue }
      for group in section.groups {
        if group.chats.count == 1 {
          result.append(.chat(group.chats[0], nested: false))
        } else {
          result.append(.group(group))
          if openGroups.contains(group.id) {
            result += group.chats.map { .chat($0, nested: true) }
          }
        }
      }
    }
    return result
  }
}
