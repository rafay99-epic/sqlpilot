import Foundation

/// Which SQLPilot this is, stamped into Info.plist (`SQLPilotChannel`) by
/// project.yml. Release builds are Stable: what CI publishes and students run.
/// Debug builds (dev.sh, Xcode) are Dev: a separate app with its own bundle id,
/// icon, SQL Server container, password, logs and editor profile. Dev never
/// updates itself and is never published.
enum Channel: String {
  case stable, dev

  static let current = Channel(rawValue: Bundle.main.infoDictionary?["SQLPilotChannel"] as? String ?? "") ?? .stable

  /// Matches CFBundleName (project.yml) and APP_NAME in setup.sh, which names the log folder.
  var appName: String { self == .dev ? "SQLPilot Dev" : "SQLPilot" }

  /// Added to what lives outside the app (~/.sqlserver-mac, the container), as setup.sh does.
  var suffix: String { self == .dev ? "-dev" : "" }
}
