import Foundation
import Observation

enum Scope: Hashable {
  case all, selected, conversations, tasks
  case project(Project)
  func name(_ text: L10n) -> String {
    switch self {
    case .all: return text("all")
    case .selected: return text("selected")
    case .conversations: return text("manual")
    case .tasks: return text("tasks")
    case .project(let key): return text.project(key)
    }
  }
}

enum SortField { case lastMessage, size }

extension Array where Element == Chat {
  var bytes: Int64 { reduce(0) { $0 + $1.bytes } }
  var tasks: Int { lazy.filter { $0.category == .task }.count }
}

@Observable final class Library {
  private(set) var chats = [Chat]()
  private(set) var sections = [ProjectSection]()
  private(set) var displayed = [ProjectSection]()
  private(set) var visible = [Chat]()
  private(set) var selected = Set<String>()
  private(set) var chosen = [Chat]()
  private(set) var scheduled = 0
  private(set) var excluded = 0
  var scope: Scope = .all { didSet { if oldValue != scope { refresh(reset: true) } } }
  var query = "" { didSet { refresh(reset: true) } }
  var expanded = Set<Project>()
  var openGroups = Set<ChatGroup.Key>()
  var sort: SortField = .lastMessage
  var descending = true
  var strings = L10n(.system) { didSet { if !query.isEmpty { refresh(reset: false) } } }

  func load(_ result: ([Chat], Int)) {
    chats = result.0
    excluded = result.1
    scheduled = chats.tasks
    sections = ProjectSection.sections(chats)
    selected.formIntersection(chats.map(\.id))
    chosen = chats.filter { selected.contains($0.id) }
    if case .project(let key) = scope, !sections.contains(where: { $0.id == key }) { scope = .all }
    refresh(reset: true)
  }

  private func refresh(reset: Bool) {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let pool: [Chat]
    switch scope {
    case .all: pool = chats
    case .selected: pool = chosen
    case .conversations: pool = chats.filter { $0.category != .task }
    case .tasks: pool = chats.filter { $0.category == .task }
    case .project(let key): pool = sections.first { $0.id == key }?.chats ?? []
    }
    visible =
      term.isEmpty ? pool : pool.filter { strings.label($0).localizedCaseInsensitiveContains(term) }
    displayed = scope == .all && term.isEmpty ? sections : ProjectSection.sections(visible)
    if reset {
      expanded = scope == .all && term.isEmpty ? [] : Set(displayed.map(\.id))
      openGroups = []
    }
  }

  func update(_ ids: Set<String>) {
    selected = ids
    chosen = chats.filter { ids.contains($0.id) }
    if scope == .selected { refresh(reset: false) }
  }

  func toggle(_ rows: [Chat]) {
    let ids = Set(rows.map(\.id))
    update(ids.isSubset(of: selected) ? selected.subtracting(ids) : selected.union(ids))
  }
  func latest(_ group: ChatGroup) {
    var ids = selected
    group.latestOnly(&ids)
    update(ids)
  }
  func disclose(_ id: Project) {
    if !expanded.insert(id).inserted { expanded.remove(id) }
  }
  func disclose(_ key: ChatGroup.Key) {
    if !openGroups.insert(key).inserted { openGroups.remove(key) }
  }
  func setSort(_ key: SortField) {
    descending = key == sort ? !descending : true
    sort = key
  }
  var rows: [ConversationRow] {
    ConversationRow.rows(
      displayed, expanded: expanded, openGroups: openGroups, sort: sort, descending: descending)
  }
}

struct Review {
  let chats: [Chat]
  let sections: [ProjectSection]
  let hidden: Int
  let bytes: Int64
  let free: Int64?
  var insufficient: Bool { free.map { $0 < bytes } ?? false }
  init(chats: [Chat], visible: [Chat], free: Int64?) {
    self.chats = chats
    sections = ProjectSection.sections(chats)
    bytes = chats.bytes
    self.free = free
    hidden = Set(chats.map(\.id)).subtracting(visible.map(\.id)).count
  }
}

struct Summary {
  let verified: Int
  let skipped: Int
  let archived: Int
  let uncertain: Int
  let pendingProjects: Int
  let pendingDates: Int
  let missingFolder: Int
  let remaining: Int
  var total: Int { verified + skipped + archived + uncertain + remaining }
  var allSkipped: Bool { skipped > 0 && skipped == total }
  init(_ records: [Record], requested: Int? = nil) {
    verified = records.lazy.filter { $0.status == "verified" }.count
    skipped = records.lazy.filter { $0.status == "skipped" }.count
    archived = records.lazy.filter { $0.status == "archived" }.count
    uncertain = records.count - verified - skipped - archived
    pendingProjects = records.lazy.filter(\.needsProject).count
    pendingDates = records.lazy.filter { $0.status == "verified" && $0.datesRestored == false }.count
    missingFolder = records.lazy.filter { $0.status == "missingFolder" }.count
    remaining = max(0, (requested ?? records.count) - records.count)
  }
}
