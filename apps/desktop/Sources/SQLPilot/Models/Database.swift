import Foundation

/// One of the student's databases, from `setup.sh databases`.
struct Database: Identifiable, Equatable {
  let name: String
  let megabytes: Int
  let lastBackup: Date?
  /// False while SQL Server can't open it, e.g. after a restore that was cut off.
  let isOnline: Bool

  var id: String { name }

  /// `database|<MB>|<last backup, unix seconds, or empty>|<state>|<name>`. The
  /// name comes last because it may itself contain `|`.
  init?(_ line: ScriptLine) {
    guard line.kind == "database", line.fields.count >= 4, let megabytes = Int(line.fields[0]) else { return nil }
    self.megabytes = megabytes
    lastBackup = TimeInterval(line.fields[1]).map(Date.init(timeIntervalSince1970:))
    isOnline = line.fields[2] == "ONLINE"
    name = line.fields.dropFirst(3).joined(separator: "|")
  }

  func summary(now: Date = .now) -> String {
    guard isOnline else { return "Can't be opened. Restore it from a backup." }
    let size = "\(megabytes) MB"
    guard let lastBackup else { return "\(size), never backed up" }
    if Calendar.current.isDate(lastBackup, inSameDayAs: now) { return "\(size), backed up today" }
    return "\(size), backed up \(lastBackup.formatted(date: .abbreviated, time: .omitted))"
  }
}

/// A `.bak` or `.sql` file the student dropped or picked.
struct DatabaseFile: Identifiable, Equatable {
  enum Kind { case backup, script }

  let url: URL
  let kind: Kind

  var id: URL { url }
  var fileName: String { url.lastPathComponent }

  init?(_ url: URL) {
    switch url.pathExtension.lowercased() {
    case "bak": kind = .backup
    case "sql": kind = .script
    default: return nil
    }
    self.url = url
  }

  /// The file's name without the " (1)" a browser adds to a second download.
  var databaseName: String {
    let stem = url.deletingPathExtension().lastPathComponent
    let clean = stem.replacing(#/\s*\(\d+\)$/#, with: "")
    return clean.isEmpty ? stem : clean
  }

  /// `name`, or `name_2`, `name_3`… when that's taken. SQL Server ignores case.
  static func freeName(_ name: String, taken: [String]) -> String {
    let taken = Set(taken.map { $0.lowercased() })
    guard taken.contains(name.lowercased()) else { return name }
    return (2...).lazy.map { "\(name)_\($0)" }.first { !taken.contains($0.lowercased()) }!
  }

  /// Whether a script says which database it's for. One that doesn't would
  /// create its tables in SQL Server's own `master`.
  var namesDatabase: Bool {
    var encoding = String.Encoding.utf8
    // SSMS saves UTF-16, which the first call detects; older tools save Windows text.
    let script = (try? String(contentsOf: url, usedEncoding: &encoding)) ?? (try? String(contentsOf: url, encoding: .windowsCP1252))
    return (script ?? "").contains(#/(?im)^\s*(USE|CREATE\s+DATABASE)\s/#)
  }
}
