import SwiftUI

// A small source-to-destination illustration shared by the browser and migration sheet.
struct TransferMark: View {
  var size: CGFloat = 58
  private static let icons: (NSImage, NSImage)? = {
    let claude = "/Applications/Claude.app"
    guard FileManager.default.fileExists(atPath: claude),
      let desktop = Bridge.desktopURL
    else { return nil }
    let source = NSWorkspace.shared.icon(forFile: claude)
    let codex = desktop.appendingPathComponent("Contents/Resources/icon-codex-light.png")
    if let destination = NSImage(contentsOf: codex) { return (source, destination) }
    if desktop.lastPathComponent == "Codex.app" {
      return (source, NSWorkspace.shared.icon(forFile: desktop.path))
    }
    return nil
  }()
  var body: some View {
    Group {
      if let (source, destination) = Self.icons {
        HStack(spacing: size * 0.12) {
          Image(nsImage: source).resizable().frame(width: size, height: size)
          Image(systemName: "arrow.right").font(.system(size: size * 0.34, weight: .semibold))
            .foregroundStyle(.secondary)
          Image(nsImage: destination).resizable().frame(width: size, height: size)
        }
      } else {
        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
          width: size * 1.22, height: size * 1.22)
      }
    }.accessibilityHidden(true)
  }
}

struct ConversationBrowser: View {
  let model: Library
  private var text: L10n { model.strings }
  var body: some View {
    VStack(spacing: 0) {
      if model.scope == .all && model.query.isEmpty && !model.chats.isEmpty {
        HStack(spacing: 14) {
          TransferMark(size: 46)
          Text(text("choose")).font(.title2.bold())
          Spacer(minLength: 0)
        }.padding(.horizontal, 26).padding(.vertical, 12)
      }
      if model.excluded > 0 {
        Label(
          text("excluded", text.number(model.excluded)), systemImage: "exclamationmark.triangle"
        )
        .font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
      }
      if model.visible.isEmpty {
        empty
      } else {
        header
        List(model.rows) { row in
          ConversationLine(model: model, row: row)
            .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 22))
            .listRowSeparator(.visible, edges: .bottom)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        }
        .listStyle(.plain)
        .id(model.scope)
      }
    }
  }
  var header: some View {
    VStack(spacing: 0) {
      Divider()
      HStack(spacing: 10) {
        SelectionBox(model: model, rows: model.visible, title: text("select.visible"))
        Text(text("conversation")).fontWeight(.medium)
        Spacer()
        sortButton(.size, text("size")).frame(width: 82, alignment: .trailing)
        sortButton(.lastMessage, text("lastMessage")).frame(width: 138, alignment: .trailing)
      }.font(.callout).foregroundStyle(.secondary)
        .padding(.leading, 26).padding(.trailing, 30).padding(.vertical, 6).background(
          .quaternary.opacity(0.3))
      Divider()
    }
  }
  private func sortButton(_ field: SortField, _ name: String) -> some View {
    Button {
      model.setSort(field)
    } label: {
      HStack(spacing: 4) {
        Text(name)
        if model.sort == field {
          Image(systemName: model.descending ? "chevron.down" : "chevron.up").font(.caption.bold())
        }
      }
    }.buttonStyle(.plain)
  }
  @ViewBuilder var empty: some View {
    if !model.query.isEmpty {
      ContentUnavailableView {
        Label(text("no.matches"), systemImage: "magnifyingglass")
      } description: {
        Text(text("no.matches.detail"))
      } actions: {
        Button(text("clear.search")) { model.query = "" }
      }
    } else if model.scope == .selected {
      ContentUnavailableView {
        Label(text("nothing.selected"), systemImage: "checkmark.circle")
      } description: {
        Text(text("empty.selection"))
      } actions: {
        Button(text("all")) { model.scope = .all }
      }
    } else {
      ContentUnavailableView {
        Label(text("empty"), systemImage: "bubble.left.and.bubble.right")
      } description: {
        Text(text(model.chats.isEmpty ? "empty.detail" : "empty.scope"))
      }
    }
  }
}

struct SelectionBox: View {
  let model: Library
  let rows: [Chat]
  let title: String
  var body: some View {
    let count = rows.lazy.filter { model.selected.contains($0.id) }.count
    let all = count == rows.count
    Button {
      model.toggle(rows)
    } label: {
      Image(systemName: all ? "checkmark.square.fill" : count > 0 ? "minus.square.fill" : "square")
        .symbolRenderingMode(.hierarchical)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(count > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .frame(width: 24, height: 24).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(title)
      .accessibilityValue(
        model.strings("checked", model.strings.number(count), model.strings.number(rows.count))
      )
      .help(model.strings(all ? "deselect" : "select"))
  }
}

struct ConversationLine: View {
  let model: Library
  let row: ConversationRow
  private var text: L10n { model.strings }
  var body: some View {
    switch row {
    case .section(let section): project(section)
    case .group(let group): groupLine(group)
    case .chat(let chat, let nested): conversation(chat, nested)
    }
  }
  func stats(_ rows: [Chat]) -> some View {
    HStack(spacing: 10) {
      Text(text.size(rows.bytes)).frame(width: 82, alignment: .trailing)
      if let date = rows[0].lastMessage {
        Text(text.date(date)).frame(width: 138, alignment: .trailing)
      } else {
        Text("—").frame(width: 138, alignment: .trailing)
          .help(text("noTime")).accessibilityLabel(text("noTime"))
      }
    }.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
      .lineLimit(1).fixedSize()
  }
  func arrow(_ open: Bool) -> some View {
    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold())
      .foregroundStyle(.secondary).frame(width: 12)
  }
  func project(_ section: ProjectSection) -> some View {
    let key = section.id
    let open = model.expanded.contains(key)
    let name = text.project(key)
    let count = section.chats.lazy.filter { model.selected.contains($0.id) }.count
    let trees = section.chats.lazy.filter(\.isWorktree).count
    return HStack(spacing: 10) {
      SelectionBox(model: model, rows: section.chats, title: name)
      Button {
        model.disclose(key)
      } label: {
        HStack(spacing: 9) {
          arrow(open)
          Image(systemName: key == .temporary ? "ellipsis.bubble.fill" : "folder.fill")
            .font(.system(size: 22)).foregroundStyle(.tint)
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
              Text(name).font(.headline).lineLimit(1)
              Text(
                count == 0
                  ? text.count(section.chats.count)
                  : text("checked", text.number(count), text.number(section.chats.count))
              )
              .font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            HStack(spacing: 6) {
              Text(text.detail(key)).truncationMode(.middle)
              if trees > 0 { Text(text("worktrees", text.number(trees))).fixedSize() }
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer(minLength: 0)
          stats(section.chats)
        }.padding(.vertical, 12).contentShape(Rectangle())
      }.buttonStyle(.plain).help(text.detail(key))
        .accessibilityLabel(text(open ? "hide.group" : "show.group", name))
    }
  }
  func groupLine(_ group: ChatGroup) -> some View {
    let first = group.chats[0]
    let open = model.openGroups.contains(group.id)
    let label = text.label(first)
    let count = group.chats.lazy.filter { model.selected.contains($0.id) }.count
    return HStack(spacing: 10) {
      SelectionBox(model: model, rows: group.chats, title: label)
      Button {
        model.disclose(group.id)
      } label: {
        HStack(spacing: 7) {
          arrow(open)
          if first.category == .task {
            Image(systemName: "clock").foregroundStyle(.orange)
          }
          VStack(alignment: .leading, spacing: 3) {
            Text(label).fontWeight(.medium).lineLimit(1)
            Text(
              count == 0
                ? text.count(group.chats.count)
                : text("checked", text.number(count), text.number(group.chats.count))
            )
            .font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
        }.padding(.vertical, 8).contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel(text(open ? "hide.group" : "show.group", label))
      Button(text("latest")) { model.latest(group) }.controlSize(.small).fixedSize()
        .disabled(first.lastMessage == nil)
        .help(text(first.lastMessage == nil ? "noTime" : "latest.detail"))
      stats(group.chats)
    }.padding(.leading, 22)
  }
  func conversation(_ chat: Chat, _ nested: Bool) -> some View {
    let title = text.label(chat)
    return HStack(spacing: 10) {
      SelectionBox(model: model, rows: [chat], title: title)
      Button {
        model.toggle([chat])
      } label: {
        HStack(spacing: 6) {
          if chat.category == .task { Image(systemName: "clock").foregroundStyle(.orange) }
          if chat.isWorktree {
            Label(text("worktree"), systemImage: "arrow.triangle.branch")
              .font(.caption).foregroundStyle(.secondary).fixedSize()
          }
          Text(title).lineLimit(1)
          Spacer(minLength: 0)
          stats([chat])
        }.padding(.vertical, 11).contentShape(Rectangle())
      }.buttonStyle(.plain).help(chat.isWorktree ? title + "\n" + chat.cwd : title)
    }.padding(.leading, nested ? 48 : 22)
  }
}
