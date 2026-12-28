import SwiftUI

@main struct Claude2Codex: App {
  var body: some Scene {
    Window("Claude2Codex", id: "main") {
      #if DISTRIBUTION
        Launch()
      #else
        Workspace().frame(minWidth: 820, minHeight: 560)
      #endif
    }
    .defaultSize(width: 1040, height: 710)
    .commands { SidebarCommands() }
  }
}

struct Workspace: View {
  @AppStorage("interfaceLanguage") private var language: Language = .system
  @State private var library = Library()
  @State private var scanning = true
  @State private var error: Error?
  @State private var review: Review?
  @State private var history = false
  @State private var visibility: NavigationSplitViewVisibility = .all
  @State private var scanID = 0
  private let home = FileManager.default.homeDirectoryForCurrentUser
  private var text: L10n { library.strings }

  var body: some View {
    NavigationSplitView(columnVisibility: $visibility) {
      Sidebar(model: library, language: $language, history: $history)
        .navigationSplitViewColumnWidth(min: 198, ideal: 222, max: 320)
    } detail: {
      VStack(spacing: 0) {
        if scanning {
          ProgressView(text("scanning")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error {
          ContentUnavailableView {
            Label(text("scan.failed"), systemImage: "exclamationmark.triangle")
          } description: {
            Text(text.error(error))
          } actions: {
            Button(text("rescan")) { scanID += 1 }
          }
        } else {
          ConversationBrowser(model: library)
          Divider()
          SelectionBar(model: library) {
            let free = try? home.resourceValues(forKeys: [
              .volumeAvailableCapacityForImportantUsageKey
            ]).volumeAvailableCapacityForImportantUsage
            review = Review(chats: library.chosen, visible: library.visible, free: free)
          }
        }
      }
      .frame(minWidth: 570, maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(nsColor: .textBackgroundColor))
      .navigationTitle(library.scope.name(text))
      .navigationSubtitle(scanning ? "Claude2Codex" : text.count(library.visible.count))
      .toolbar {
        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            scanID += 1
          } label: {
            Label(text("rescan"), systemImage: "arrow.clockwise")
          }
          .keyboardShortcut("r", modifiers: .command).help(text("rescan")).disabled(scanning)
          Menu {
            Button(text("expand")) { library.expanded = Set(library.displayed.map(\.id)) }
            Button(text("collapse")) {
              library.expanded = []
              library.openGroups = []
            }
            Divider()
            Button(text("select.visible")) {
              library.update(library.selected.union(library.visible.map(\.id)))
            }
            .disabled(library.visible.isEmpty)
            Button(text("clear")) { library.update([]) }.disabled(library.selected.isEmpty)
          } label: {
            Label(text("options"), systemImage: "list.bullet")
          }
          .help(text("options")).disabled(scanning)
        }
      }
      .searchable(text: $library.query, placement: .toolbar, prompt: Text(text("search")))
    }
    .environment(\.locale, text.locale)
    .onChange(of: language, initial: true) { library.strings = L10n(language) }
    .task(id: scanID) {
      scanning = true
      error = nil
      do {
        let source = Catalog(home: home)
        let result = try await Task.detached(priority: .userInitiated) { try source.scan() }.value
        guard !Task.isCancelled else { return }
        library.load(result)
      } catch { self.error = error }
      scanning = false
    }
    .sheet(item: $review) { plan in
      TransferSheet(plan: plan, text: text, home: home) { done in
        library.update(library.selected.subtracting(done))
      }
    }
    .sheet(isPresented: $history) { HistorySheet(home: home, text: text) }
  }
}

extension Review: Identifiable { var id: String { chats.first?.id ?? "" } }

struct Sidebar: View {
  @Bindable var model: Library
  @Binding var language: Language
  @Binding var history: Bool
  @State private var showLanguage = false
  private var text: L10n { model.strings }
  var body: some View {
    List(
      selection: Binding<Scope?>(
        get: { model.scope }, set: { if let value = $0 { model.scope = value } })
    ) {
      Section(text("library")) {
        item(.all, "bubble.left.and.bubble.right", model.chats.count)
        item(.selected, "checkmark.circle", model.selected.count)
        item(.conversations, "person.bubble", model.chats.count - model.scheduled)
        item(.tasks, "clock", model.scheduled)
      }
      Section(text("projects")) {
        ForEach(model.sections) { section in
          item(
            .project(section.id), section.id == .temporary ? "ellipsis.bubble" : "folder",
            section.chats.count
          )
          .help(text.detail(section.id))
        }
      }
    }
    .listStyle(.sidebar)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 4) {
        Divider().padding(.bottom, 4)
        Button {
          history = true
        } label: {
          footerLabel(text("history"), icon: "clock.arrow.circlepath")
        }
        .buttonStyle(.plain)
        .keyboardShortcut("h", modifiers: [.command, .shift])
        Button {
          showLanguage.toggle()
        } label: {
          footerLabel(text.language.native, icon: "globe", hasMenu: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text("language"))
        .accessibilityValue(text.language.native)
        .popover(isPresented: $showLanguage, arrowEdge: .top) {
          VStack(alignment: .leading, spacing: 4) {
            Text(text("language")).font(.headline).padding(.horizontal, 8).padding(.vertical, 4)
            ForEach(Language.allCases) { lang in
              Button {
                language = lang
                showLanguage = false
              } label: {
                HStack(spacing: 8) {
                  Image(systemName: "checkmark").foregroundStyle(.tint).opacity(
                    language == lang ? 1 : 0)
                  Text(lang == .system ? text("system") : lang.native)
                  Spacer()
                }.frame(height: 24).contentShape(Rectangle())
              }
              .buttonStyle(.borderless)
              .foregroundStyle(.primary)
              .accessibilityAddTraits(language == lang ? .isSelected : [])
            }
          }.padding(12).frame(width: 190)
        }
      }.padding(.horizontal, 12).padding(.bottom, 12)
    }
  }
  private func footerLabel(_ label: String, icon: String, hasMenu: Bool = false) -> some View {
    HStack(spacing: 7) {
      Image(systemName: icon).font(.system(size: 15)).frame(width: 22)
      Text(label).lineLimit(1)
      Spacer(minLength: 0)
      if hasMenu {
        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    .contentShape(Rectangle())
  }
  func item(_ scope: Scope, _ icon: String, _ count: Int) -> some View {
    Label(scope.name(text), systemImage: icon).lineLimit(1).padding(.vertical, 4)
      .badge(Text(text.number(count))).tag(scope)
  }
}

struct SelectionBar: View {
  let model: Library
  let action: () -> Void
  private var text: L10n { model.strings }
  var body: some View {
    HStack(spacing: 12) {
      if model.selected.isEmpty {
        Label(text("nothing.selected"), systemImage: "checkmark.circle").foregroundStyle(.secondary)
      } else {
        Button {
          model.query = ""
          model.scope = .selected
        } label: {
          Label(
            text("selection", text.number(model.selected.count), text.size(model.chosen.bytes)),
            systemImage: "checkmark.circle.fill"
          )
          .fontWeight(.medium)
        }.buttonStyle(.plain).help(text("review.selection"))
        Button(text("clear")) { model.update([]) }.buttonStyle(.link)
      }
      Spacer()
      Button(text("continue"), action: action)
        .buttonStyle(.borderedProminent).controlSize(.large)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(model.selected.isEmpty)
    }.lineLimit(1).padding(.horizontal, 22).padding(.vertical, 14)
      .background(.bar)
  }
}
