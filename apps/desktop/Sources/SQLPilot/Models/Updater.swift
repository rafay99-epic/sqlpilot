import AppKit
import Observation

/// Checks GitHub releases every 6 hours; scripts/update.sh installs after the app quits.
@MainActor
@Observable
final class Updater {
  enum Status: Equatable {
    case idle, checking, upToDate, available(Release), failed(String)
  }

  struct Release: Equatable {
    let version: String
    let dmg: URL
  }

  /// Dev builds never update; they're whatever the branch is.
  static let isEnabled = Channel.current == .stable

  static let releasesPage = URL(string: "https://github.com/rafay99-epic/sqlpilot/releases/latest")!
  private static let latestRelease = URL(string: "https://api.github.com/repos/rafay99-epic/sqlpilot/releases/latest")!

  private(set) var status: Status = .idle
  private var timer: Timer?

  var available: Release? {
    if case let .available(release) = status { release } else { nil }
  }

  func startChecking() {
    guard Self.isEnabled, timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
      Task { @MainActor in await self?.check() }
    }
    Task { await check() }
  }

  func check() async {
    guard Self.isEnabled, status != .checking else { return }
    status = .checking
    do {
      var request = URLRequest(url: Self.latestRelease, timeoutInterval: 20)
      request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
      request.setValue("SQLPilot/\(AppVersion.short)", forHTTPHeaderField: "User-Agent")
      let (data, response) = try await URLSession.shared.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
      if let release = try Self.release(from: data, newerThan: AppVersion.short) {
        Log.info("Update available: \(release.version)")
        status = .available(release)
      } else {
        status = .upToDate
      }
    } catch {
      Log.error("Update check failed: \(error.localizedDescription)")
      status = .failed(error.localizedDescription)
    }
  }

  func checkAndReport(canInstall: Bool) async {
    await check()
    let alert = NSAlert()
    switch status {
    case let .available(release):
      alert.messageText = "SQLPilot \(release.version) is available"
      alert.informativeText = canInstall
        ? "You have \(AppVersion.display). SQLPilot quits, updates and reopens. The database keeps running."
        : "You have \(AppVersion.display). Install it from the SQLPilot window once the current task finishes."
      if canInstall {
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Later")
      }
      if alert.runModal() == .alertFirstButtonReturn, canInstall { install() }
    case .upToDate:
      alert.messageText = "SQLPilot is up to date"
      alert.informativeText = "Version \(AppVersion.display) is the newest."
      alert.runModal()
    case let .failed(message):
      alert.messageText = "Couldn't check for updates"
      alert.informativeText = message
      alert.runModal()
    case .idle, .checking:
      return
    }
  }

  func install() {
    guard let release = available else { return }
    let fm = FileManager.default
    let app = Bundle.main.bundleURL
    let brew = Self.homebrew()
    guard brew != nil || fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
      Log.info("Can't replace \(app.path) in place; opening the download page")
      NSWorkspace.shared.open(Self.releasesPage)
      return
    }
    do {
      guard let bundled = Bundle.main.url(forResource: "update", withExtension: "sh", subdirectory: "scripts") else {
        throw CocoaError(.fileNoSuchFile)
      }
      // A copy, since the bundle update.sh ships in gets replaced.
      let script = fm.temporaryDirectory.appendingPathComponent("sqlpilot-update-\(UUID().uuidString).sh")
      try fm.copyItem(at: bundled, to: script)
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/bash")
      process.arguments = [script.path, String(getpid()), app.path, release.version, release.dmg.absoluteString, brew ?? ""]
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
    } catch {
      Log.error("Update couldn't start: \(error.localizedDescription)")
      status = .failed(error.localizedDescription)
      return
    }
    Log.info("Updating to \(release.version)\(brew == nil ? "" : " with Homebrew"); SQLPilot reopens when it's done")
    NSApp.terminate(nil)
  }

  nonisolated static func release(from data: Data, newerThan current: String) throws -> Release? {
    struct Latest: Decodable {
      struct Asset: Decodable {
        let name: String
        let browserDownloadUrl: URL
      }
      let tagName: String
      let assets: [Asset]
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let latest = try decoder.decode(Latest.self, from: data)
    let version = latest.tagName.hasPrefix("v") ? String(latest.tagName.dropFirst()) : latest.tagName
    guard isNewer(version, than: current),
          let dmg = latest.assets.first(where: { $0.name == "SQLPilot.dmg" }) else { return nil }
    return Release(version: version, dmg: dmg.browserDownloadUrl)
  }

  nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
    let parts = { (version: String) in version.split(separator: ".").map { Int($0) ?? 0 } }
    return parts(current).lexicographicallyPrecedes(parts(candidate))
  }

  private static func homebrew() -> String? {
    let fm = FileManager.default
    return ["/opt/homebrew", "/usr/local"]
      .first { fm.fileExists(atPath: "\($0)/Caskroom/sqlpilot") && fm.isExecutableFile(atPath: "\($0)/bin/brew") }
      .map { "\($0)/bin/brew" }
  }
}
