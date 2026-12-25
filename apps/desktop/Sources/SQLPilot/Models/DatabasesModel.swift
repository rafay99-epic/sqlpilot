import AppKit
import Observation
import UniformTypeIdentifiers

/// The Databases tab: the list, and opening, backing up and restoring files.
/// setup.sh does the work; ServerModel keeps everything else locked meanwhile.
@MainActor
@Observable
final class DatabasesModel {
  static let sample = "AdventureWorks2022"

  /// Where to run a script: the database it names, a new one, or one on the list.
  enum ScriptTarget: Hashable {
    case named, new(String), existing(String)
  }

  /// A backup whose name is taken, waiting for Keep Both or Replace.
  struct Clash: Equatable {
    let file: DatabaseFile
    let existing: Database
    /// Nil when the student picked the database to replace, so there's nothing to keep both of.
    let freeName: String?

    var message: String {
      let ask = freeName.map { "Keep both to add the file as \($0). " } ?? ""
      let safety = existing.isOnline ? " A backup of the old one is saved first." : ""
      return "\(ask)Replacing swaps \(existing.name) for what's in \(file.fileName).\(safety)"
    }
  }

  struct Done: Equatable {
    let message: String
    var file: URL?
  }

  private(set) var list: [Database] = []
  private(set) var loaded = false
  private(set) var done: Done?
  var failure: String?
  var clash: Clash?
  var script: DatabaseFile?

  private let server: ServerModel

  init(server: ServerModel) { self.server = server }

  var hasSample: Bool { list.contains { $0.name.caseInsensitiveCompare(Self.sample) == .orderedSame } }

  func refresh() async {
    guard server.phase == .on, let lines = await server.databaseLines() else { return }
    list = lines.compactMap(ScriptLine.init).compactMap(Database.init)
    loaded = true
  }

  // MARK: Opening files

  func pickFile() {
    if let url = Self.openPanel(["bak", "sql"]) { Task { await open(url) } }
  }

  /// Starts the server if it's off, then restores the backup or asks where to run the script.
  func open(_ url: URL) async {
    guard clash == nil, script == nil else { return } // one question at a time
    guard let file = DatabaseFile(url) else {
      failure = "SQLPilot opens .bak and .sql files. \(url.lastPathComponent) isn't one."
      return
    }
    if let problem = await server.ensureOn() { return failure = problem }
    await refresh()
    switch file.kind {
    case .script: script = file
    case .backup:
      let name = file.databaseName
      if let existing = list.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
        clash = Clash(file: file, existing: existing, freeName: DatabaseFile.freeName(name, taken: list.map(\.name)))
      } else {
        await restore(file, as: name)
      }
    }
  }

  func restore(_ file: DatabaseFile, as name: String, replacing: Bool = false) async {
    await job(.restore, [file.url.path, name] + (replacing ? ["--replace"] : []),
              title: "Restoring \(name)…", done: Done(message: "\(name) is ready"))
  }

  func run(_ file: DatabaseFile, in target: ScriptTarget) async {
    let arguments = switch target {
    case .named: [String]()
    case let .new(name): [name, "--new"]
    case let .existing(name): [name]
    }
    await job(.run, [file.url.path] + arguments, title: "Running \(file.fileName)…", done: Done(message: "\(file.fileName) finished"))
  }

  func addSample() async {
    await job(.sample, [], title: "Downloading \(Self.sample)…", done: Done(message: "\(Self.sample) is ready"))
  }

  // MARK: One database

  func backUp(_ database: Database) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "\(database.name.replacing("/", with: "-")).bak"
    panel.allowedContentTypes = Self.types(["bak"])
    guard panel.runModal() == .OK, let url = panel.url else { return }
    Task {
      // The panel already asked about replacing a file.
      await job(.backup, [database.name, url.path, "--replace"], title: "Backing up \(database.name)…",
                done: Done(message: "Saved \(url.lastPathComponent)", file: url))
    }
  }

  func pickBackup(replacing database: Database) {
    guard let url = Self.openPanel(["bak"]), let file = DatabaseFile(url) else { return }
    clash = Clash(file: file, existing: database, freeName: nil)
  }

  // MARK: Helpers

  private func job(_ command: SetupScript.Command, _ arguments: [String], title: String, done result: Done) async {
    done = nil
    failure = await server.runJob(command, arguments, title: title)
    if failure == nil { done = result }
    await refresh()
  }

  private static func openPanel(_ extensions: [String]) -> URL? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = types(extensions)
    return panel.runModal() == .OK ? panel.url : nil
  }

  private static func types(_ extensions: [String]) -> [UTType] {
    extensions.compactMap { UTType(filenameExtension: $0) }
  }
}
