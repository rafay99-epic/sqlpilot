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
  private let script = SetupScript.bundled
  private let passwordFile = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".sqlserver-mac/sa_password")

  var isOn: Bool { phase == .on }
  var canToggle: Bool { phase == .on || phase == .off }

  /// The student's editor pick, kept in defaults where the `sqlserver ui`
  /// helper reads it too.
  private var preferredEditor = Editor(rawValue: UserDefaults.standard.string(forKey: "editor") ?? "") {
    didSet { UserDefaults.standard.set(preferredEditor?.rawValue, forKey: "editor") }
  }

  /// The editor Open uses: the pick if it's installed, else the first one
  /// installed. With none installed, the one setup will install. The pickers
  /// set it when both or neither are installed.
  var editor: Editor {
    get {
      let installed = report.editors
      if let pick = preferredEditor, installed.isEmpty || installed.contains(pick) { return pick }
      return installed.first ?? .vscode
    }
    set { preferredEditor = newValue }
  }

  var canOpenEditor: Bool { isOn && !report.editors.isEmpty }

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
    for _ in 0..<40 {
      await readStatus()
      if keepPhase { return }
      guard report.state == .starting else { return applyState() }
      phase = .starting
      try? await Task.sleep(for: .seconds(3))
    }
    phase = .broken("SQL Server is taking too long to start.")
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
  /// setup.sh is safe to re-run and fixes whatever is missing. It sets up
  /// every installed editor, and installs `editor` when there's none.
  func setup() async {
    guard !phase.isBusy || phase == .checking else { return }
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
      // Setup just fetched the newest tools; no upgrade pass for this version.
      UserDefaults.standard.set(AppVersion.short, forKey: Self.toolsVersionKey)
      await refresh()
      if phase == .on { openEditor() }
    } else {
      Log.error("Setup failed: \(failure ?? "exit \(status)")")
      phase = .broken(failure ?? "Setup stopped before it finished.")
      await refresh(keepPhase: true)
    }
  }

  private static let toolsVersionKey = "toolsUpdatedFor"

  /// On the first launch of a new SQLPilot version, brings the student's tools
  /// along (setup.sh upgrade): newest editor extensions, dotnet-ef and SQL
  /// Server 2022 image, databases kept. Runs once per version; if the server
  /// is busy or broken, or the pass fails, it tries again next launch. Off in
  /// debug builds, whose version changes with every commit.
  func upgradeIfUpdated() async {
    #if !DEBUG
    let defaults = UserDefaults.standard
    guard defaults.string(forKey: Self.toolsVersionKey) != AppVersion.short else { return }
    switch phase {
    case .notInstalled:
      break  // setup will fetch the newest tools anyway
    case .on, .off:
      Log.info("Updating tools for SQLPilot \(AppVersion.short)")
      phase = .upgrading("")
      let status = await run(.upgrade) { raw in
        guard let line = ScriptLine(raw) else { return }
        switch line.kind {
        case "progress": self.phase = .upgrading(line.fields.last ?? "")
        case "detail": self.phase = .upgrading(line.text)
        default: return
        }
      }
      await refresh()
      guard status == 0 else { return }
    default:
      return
    }
    defaults.set(AppVersion.short, forKey: Self.toolsVersionKey)
    #endif
  }

  func start() async {
    guard canToggle else { return }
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
    Log.info("Stop pressed")
    phase = .stopping
    _ = await run(.stop) { _ in }
    await refresh()
  }

  func setRunning(_ on: Bool) {
    Task { on ? await start() : await stop() }
  }

  func openEditor() {
    guard !report.editors.isEmpty else { return }
    editor.open(port: report.port)
  }

  func copyConnectionString() {
    Clipboard.copy("Server=localhost,\(report.port);Database=YourDb;User Id=sa;Password=\(password);TrustServerCertificate=True;")
  }

  func copyProblemReport() {
    Clipboard.copy(ProblemReport.make(version: AppVersion.display, phase: phase, checks: report.checks, log: Log.tail(80), secret: password))
  }

  private var password: String {
    (try? String(contentsOf: passwordFile, encoding: .utf8)) ?? ""
  }

  // MARK: Script

  private func run(_ command: SetupScript.Command, environment: [String: String] = [:], onLine: (String) -> Void) async -> Int32 {
    let status = await script.run(command, environment: environment, onLine: onLine)
    if status != 0 { Log.error("setup.sh \(command.rawValue) exited with \(status)") }
    return status
  }
}
