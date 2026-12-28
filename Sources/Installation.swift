import Foundation
import Security

// Only release builds use this at launch. Keep the original download intact, including
// any quarantine attributes, and never request administrator privileges.
struct Installation {
  enum Action { case copy, open, update, conflict }
  let source: URL
  let destination: URL
  let action: Action
  private let previousBuild: Int?

  static func pending() -> Installation? {
    let fm = FileManager.default
    let system = fm.urls(for: .applicationDirectory, in: .localDomainMask).first!
    let personal = fm.urls(for: .applicationDirectory, in: .userDomainMask).first!
    return Installation(source: Bundle.main.bundleURL, system: system, personal: personal)
  }

  init?(source: URL, system: URL, personal: URL) {
    let fm = FileManager.default
    let folders = [system, personal]
    guard source.pathExtension == "app",
      !folders.contains(where: { source.path.hasPrefix($0.path + "/") })
    else { return nil }
    self.source = source
    let candidates = folders.map {
      $0.appendingPathComponent("Claude2Codex.app", isDirectory: true)
    }
    let target =
      candidates.first { fm.fileExists(atPath: $0.path) }
      ?? candidates[fm.isWritableFile(atPath: system.path) ? 0 : 1]
    destination = target
    previousBuild = Self.build(at: target)
    if !fm.fileExists(atPath: target.path) {
      action = .copy
    } else if let previousBuild, let version = Self.build(at: source), previousBuild < version {
      action = .update
    } else if previousBuild != nil && fm.contentsEqual(atPath: source.path, andPath: target.path) {
      action = .open
    } else {
      action = .conflict
    }
  }

  private static func build(at app: URL) -> Int? {
    guard (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
      let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? Object,
      info["CFBundleIdentifier"] as? String == "com.shawbaobao.Claude2Codex",
      let value = info["CFBundleVersion"] as? String
    else { return nil }
    return Int(value)
  }

  private func verify(_ app: URL) throws {
    var code: SecStaticCode?
    let flags = SecCSFlags(rawValue: 0)
    guard Self.build(at: app) != nil,
      SecStaticCodeCreateWithPath(app as CFURL, flags, &code) == errSecSuccess, let code,
      SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    else { throw Problem("install.failed") }
  }

  func install(confirmedUpdate: Bool) throws {
    let fm = FileManager.default
    switch action {
    case .open:
      try verify(destination)
      return
    case .update:
      guard confirmedUpdate else { throw Problem("install.conflict") }
    case .conflict: throw Problem("install.conflict")
    case .copy: break
    }
    let parent = destination.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let staging = try fm.url(
      for: .itemReplacementDirectory, in: .userDomainMask,
      appropriateFor: parent, create: true)
    defer { try? fm.removeItem(at: staging) }
    let staged = staging.appendingPathComponent(destination.lastPathComponent)
    try fm.copyItem(at: source, to: staged)
    try verify(staged)
    if action == .update {
      guard Self.build(at: destination) == previousBuild else { throw Problem("install.conflict") }
      try verify(destination)
      _ = try fm.replaceItemAt(destination, withItemAt: staged, options: .usingNewMetadataOnly)
    } else {
      try fm.moveItem(at: staged, to: destination)
    }
    try verify(destination)
  }
}
