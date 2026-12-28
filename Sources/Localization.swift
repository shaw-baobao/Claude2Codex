import Foundation

enum Language: String, CaseIterable, Identifiable {
  case system
  case english = "en"
  case simplified = "zh-Hans"
  case traditional = "zh-Hant"
  case japanese = "ja"
  var id: String { rawValue }
  var native: String {
    switch self {
    case .system: return ""
    case .english: return "English"
    case .simplified: return "简体中文"
    case .traditional: return "繁體中文"
    case .japanese: return "日本語"
    }
  }
}

// Select a resource bundle per window. This doesn't override AppleLanguages for other apps.
struct L10n {
  let language: Language
  let locale: Locale
  private let bundle: Bundle
  init(_ choice: Language, resources: URL? = Bundle.main.resourceURL) {
    let supported = Language.allCases.filter { $0 != .system }.map(\.rawValue)
    let best = Bundle.preferredLocalizations(from: supported).first ?? "en"
    let lang = choice == .system ? Language(rawValue: best) ?? .english : choice
    language = lang
    locale = choice == .system ? .autoupdatingCurrent : Locale(identifier: lang.rawValue)
    bundle =
      resources.flatMap { Bundle(url: $0.appendingPathComponent(lang.rawValue + ".lproj")) }
      ?? .main
  }

  func callAsFunction(_ key: String, _ arguments: String...) -> String {
    let value = bundle.localizedString(forKey: key, value: nil, table: nil)
    if arguments.isEmpty { return value }
    return String(format: value, locale: locale, arguments: arguments)
  }
  func number(_ n: Int) -> String { n.formatted(.number.locale(locale)) }
  func count(_ n: Int) -> String { self(n == 1 ? "count.one" : "count.many", number(n)) }
  func reviewSummary(_ review: Review) -> String {
    let summary = self("review.summary", count(review.chats.count), size(review.bytes))
    let tasks = review.chats.tasks
    if tasks == 0 { return summary }
    if tasks == review.chats.count { return self("review.summary", summary, self("tasks")) }
    return self("review.tasks", summary, number(tasks))
  }
  func size(_ bytes: Int64) -> String {
    bytes.formatted(
      .byteCount(style: .file, allowedUnits: [.kb, .mb, .gb, .tb], spellsOutZero: false).locale(
        locale))
  }
  func date(_ date: Date) -> String {
    date.formatted(.dateTime.year().month(.twoDigits).day().hour().minute().locale(locale))
  }
  func project(_ project: Project) -> String {
    if case .folder(let path) = project { return (path as NSString).lastPathComponent }
    return self("temporary")
  }
  func detail(_ project: Project) -> String {
    if case .folder(let path) = project { return (path as NSString).abbreviatingWithTildeInPath }
    return self("temporary.detail")
  }
  func label(_ chat: Chat) -> String {
    guard chat.label.isEmpty else { return chat.label }
    switch chat.category {
    case .task: return self("untitled.task")
    case .reminder: return self("reminder")
    case .command: return self("command")
    case .conversation: return self("untitled")
    }
  }
  func error(_ error: Error) -> String {
    if let problem = error as? Problem { return self(problem.text) }
    return error.localizedDescription
  }
}
