import Foundation
import Observation

/// App state and actions. Every decision about what's installed or broken is
/// made by setup.sh; this turns its output into a phase the views render.
@MainActor
@Observable
final class ServerModel {
  private(set) var phase: ServerPhase = .checking
  private(set) var report = StatusReport()
  private(set) var checkedAt: Date?

  private var refreshing = false
  private var preparingEditors = false
  /// Bumped when an action starts, so a status check already in flight
  /// doesn't overwrite its phase with what was true before it.
  private var actionCount = 0
  private let script = SetupScript.bundled
  private let passwordFile = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".sqlserver-mac\(Channel.current.suffix)/sa_password")

  var isOn: Bool {
    if case .working = phase { return true }
    return phase == .on
  }
  var canToggle: Bool { phase == .on || phase == .off }

  /// Shared with the `sqlserver ui` helper through defaults.
  private var preferredEditor = Editor(rawValue: UserDefaults.standard.string(forKey: "editor") ?? "") {
    didSet { UserDefaults.standard.set(preferredEditor?.rawValue, forKey: "editor") }
  }

  var editor: Editor {
    get {
      let installed = report.editors
      if let pick = preferredEditor, installed.isEmpty || installed.contains(pick) { return pick }
      return installed.first ?? .vscode
    }
    set { preferredEditor = newValue }
  }

  /// Off counts too: opening the editor starts the server first.
  var canOpenEditor: Bool { canToggle && !report.editors.isEmpty }

  // MARK: Checking

  /// For automatic triggers (window opens, app comes to the front): skips
  /// when an action is running or a check is already in flight.
  func refreshIfIdle() async {
    guard !refreshing, !phase.isBusy || phase == .checking else { return }
    await refresh()
  }

  /// Re-reads `setup.sh status`. While SQL Server is still starting it checks
  /// again every 3 s, for up to 2 minutes. With `keepPhase`, only the health
  /// list updates, so a failure message stays on screen.
  func refresh(keepPhase: Bool = false) async {
    refreshing = true
    defer { refreshing = false }
    let action = actionCount
    for _ in 0..<40 {
      await readStatus()
      if keepPhase || action != actionCount { return }
      guard report.state == .starting else { return applyState() }
      phase = .starting
      try? await Task.sleep(for: .seconds(3))
    }
    phase = .broken("SQL Server is taking too long to start.")
  }

  /// Downloads what an editor would otherwise fetch during its first connection.
  /// Runs in the background after a check, since editors update their extensions
  /// on their own; it does nothing when all is in place.
  func prepareEditors() async {
    guard !preparingEditors, phase == .on || phase == .off else { return }
    preparingEditors = true
    defer { preparingEditors = false }
    _ = await run(.editors) { _ in }
  }

  private func readStatus() async {
    var lines: [String] = []
    _ = await run(.status) { lines.append($0) }
    report = StatusReport(lines: lines)
    checkedAt = .now
  }

  private func applyState() {
    let before = phase
    defer { if phase != before { Log.info("State: \(phase.title)\(report.reason.map { " (\($0))" } ?? "")") } }
    switch report.state {
    case .notInstalled: phase = .notInstalled
    case .broken: phase = .broken(report.reason ?? "Something isn't set up.")
    case .on: phase = .on
    case .off: phase = .off
    case .starting: phase = .starting
    case nil: phase = .broken("Couldn't check the database.")
    }
  }

  // MARK: Actions

  /// First-time install, and the repair behind every "Repair" button:
  /// setup.sh is safe to re-run and fixes whatever is missing.
  func setup() async {
    guard !phase.isBusy || phase == .checking else { return }
    actionCount += 1
    Log.info("Setup or repair started")
    var progress = SetupProgress()
    phase = .installing(progress)
    var failure: String?
    let status = await run(.setup, environment: ["SQLSETUP_EDITOR": editor.rawValue]) { raw in
      guard let line = ScriptLine(raw) else { return }
      switch line.kind {
      case "progress": progress = SetupProgress(step: Int(line.fields[0]) ?? progress.step)
      case "detail": progress.detail = line.text
      case "error": failure = line.text
      default: return
      }
      self.phase = .installing(progress)
    }
    if status == 0 {
      Log.info("Setup finished")
      UserDefaults.standard.set(AppVersion.short, forKey: Self.toolsVersionKey)
      await refresh()
      if phase == .on { await openEditor() }
    } else {
      Log.error("Setup failed: \(failure ?? "exit \(status)")")
      phase = .broken(failure ?? "Setup stopped before it finished.")
      await refresh(keepPhase: true)
    }
  }

  private static let toolsVersionKey = "toolsUpdatedFor"

  /// Stable only: runs `setup.sh upgrade` once per new version; retried next launch until it succeeds.
  func upgradeIfUpdated() async {
    guard Channel.current == .stable else { return }
    let defaults = UserDefaults.standard
    guard defaults.string(forKey: Self.toolsVersionKey) != AppVersion.short else { return }
    switch phase {
    case .notInstalled:
      break
    case .on, .off:
      actionCount += 1
      Log.info("Updating tools for \(Channel.current.appName) \(AppVersion.short)")
      phase = .upgrading("")
      let status = await run(.upgrade) { raw in
        guard let line = ScriptLine(raw), ["progress", "detail"].contains(line.kind) else { return }
        self.phase = .upgrading(line.kind == "detail" ? line.text : line.fields.last ?? "")
      }
      await refresh()
      guard status == 0 else { return }
    default:
      return
    }
    defaults.set(AppVersion.short, forKey: Self.toolsVersionKey)
  }

  func start() async {
    guard canToggle else { return }
    actionCount += 1
    Log.info("Start pressed")
    phase = .starting
    var failure: String?
    let status = await run(.start) { raw in
      if let line = ScriptLine(raw), line.kind == "error" { failure = line.text }
    }
    if status == 0 {
      await refresh()
    } else {
      Log.error("Start failed: \(failure ?? "exit \(status)")")
      phase = .broken(failure ?? "The database didn't start.")
      await refresh(keepPhase: true)
    }
  }

  func stop() async {
    guard canToggle else { return }
    actionCount += 1
    Log.info("Stop pressed")
    phase = .stopping
    _ = await run(.stop) { _ in }
    await refresh()
  }

  func setRunning(_ on: Bool) {
    Task { on ? await start() : await stop() }
  }

  /// Opens the editor connected to the server, starting the server first if
  /// it's off. The log line says what the editor was handed, since what
  /// happens next is only in the editor's own log.
  func openEditor() async {
    guard !report.editors.isEmpty else { return Log.error("No SQL editor to open: VS Code and Cursor aren't installed") }
    if phase == .off { await start() }
    guard phase == .on else { return Log.error("\(editor.name) not opened: the server isn't on") }
    let health = report.checks.first { $0.id == editor.rawValue }?.detail ?? "unknown"
    Log.info("Opening \(editor.name) on port \(report.port) (editor check: \(health))")
    do { try await editor.open(port: report.port) } catch { Log.error("\(editor.name) didn't open: \(error.localizedDescription)") }
  }

  // MARK: Databases

  /// Starts the server if it's off. Returns why it isn't on, or nil when it is.
  func ensureOn() async -> String? {
    if phase == .off { await start() }
    switch phase {
    case .on: return nil
    case let .broken(reason): return reason
    default: return "SQLPilot is busy. Try again in a moment."
    }
  }

  /// `setup.sh databases`, or nil if it failed.
  func databaseLines() async -> [String]? {
    var lines: [String] = []
    return await run(.databases) { lines.append($0) } == 0 ? lines : nil
  }

  /// Runs one database job with the switch and every other action locked, so
  /// nothing stops the server halfway. Returns why it failed, or nil.
  func runJob(_ command: SetupScript.Command, _ arguments: [String], title: String) async -> String? {
    if let problem = await ensureOn() { return problem }
    actionCount += 1
    phase = .working(title)
    var failure: String?
    let status = await run(command, arguments) { raw in
      guard let line = ScriptLine(raw) else { return }
      switch line.kind {
      case "detail": self.phase = .working(line.text)
      case "error": failure = line.text
      default: break
      }
    }
    phase = .on
    await refresh()
    return status == 0 ? nil : failure ?? "It stopped before it finished. Help > Show Today's Log has the details."
  }

  func copyConnectionString(database: String = "YourDb") {
    Clipboard.copy("Server=localhost,\(report.port);Database=\(Self.connectionValue(database));User Id=sa;Password=\(password);TrustServerCertificate=True;")
  }

  /// Quotes a name that would break a connection string, e.g. one with a `;`.
  static func connectionValue(_ name: String) -> String {
    guard name.contains(where: { ";='\"".contains($0) }) || name != name.trimmingCharacters(in: .whitespaces) else { return name }
    return "\"\(name.replacingOccurrences(of: "\"", with: "\"\""))\""
  }

  func copyProblemReport() {
    Clipboard.copy(ProblemReport.make(version: AppVersion.display, phase: phase, checks: report.checks, log: Log.tail(80), secret: password))
  }

  private var password: String {
    (try? String(contentsOf: passwordFile, encoding: .utf8)) ?? ""
  }

  // MARK: Script

  private func run(_ command: SetupScript.Command, _ arguments: [String] = [], environment: [String: String] = [:], onLine: (String) -> Void) async -> Int32 {
    let status = await script.run(command, arguments, environment: environment, onLine: onLine)
    if status != 0 { Log.error("setup.sh \(command.rawValue) exited with \(status)") }
    return status
  }
}
