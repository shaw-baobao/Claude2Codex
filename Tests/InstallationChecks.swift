import Foundation

func checkInstallation(_ app: URL) throws {
  let fm = FileManager.default
  let base = app.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: base) }
  let system = base.appendingPathComponent("Applications")
  let personal = base.appendingPathComponent("User/Applications")
  try fm.createDirectory(at: system, withIntermediateDirectories: true)
  func plan(_ source: URL) -> Installation? {
    Installation(source: source, system: system, personal: personal)
  }
  let fresh = plan(app)!
  precondition(
    fresh.action == .copy && fresh.destination.deletingLastPathComponent().path == system.path)
  try fresh.install(confirmedUpdate: false)
  precondition(plan(fresh.destination) == nil && plan(app)?.action == .open)
  precondition(fm.contentsEqual(atPath: app.path, andPath: fresh.destination.path))
  let other = Installation(
    source: app, system: base.appendingPathComponent("Unavailable"), personal: personal)!
  try other.install(confirmedUpdate: false)
  precondition(other.destination.deletingLastPathComponent().path == personal.path)
  precondition(plan(other.destination) == nil)

  let installed = fresh.destination
  let plist = installed.appendingPathComponent("Contents/Info.plist")
  var info =
    try PropertyListSerialization.propertyList(
      from: Data(contentsOf: plist), format: nil) as! Object
  func writeInfo() throws {
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: plist)
  }
  info["CFBundleVersion"] = "1"
  try writeInfo()
  let signing = Process()
  signing.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
  signing.arguments = ["--force", "--sign", "-", installed.path]
  try signing.run()
  signing.waitUntilExit()
  precondition(signing.terminationStatus == 0)
  let update = plan(app)!
  precondition(update.action == .update)
  do {
    try update.install(confirmedUpdate: false)
    preconditionFailure("Unconfirmed update")
  } catch let error as Problem { precondition(error.text == "install.conflict") }
  try update.install(confirmedUpdate: true)
  precondition(plan(app)?.action == .open)
  info["CFBundleIdentifier"] = "org.example.differentApp"
  try writeInfo()
  precondition(plan(app)?.action == .conflict)
  do {
    try plan(app)!.install(confirmedUpdate: true)
    preconditionFailure("Overwrote an unrelated app")
  } catch let error as Problem { precondition(error.text == "install.conflict") }
  print(
    "PASS: signed install, user fallback, repeat launch, update confirmation and name conflicts")
}
