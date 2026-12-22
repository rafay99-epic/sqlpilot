import Foundation

/// Which SQLPilot this is. Release builds are Stable: what CI publishes and
/// students run. Debug builds (dev.sh, Xcode) are Dev: a separate app with its
/// own bundle id, icon, SQL Server container, password, logs and editor
/// profile. Dev never updates itself and is never published.
///
/// Set at compile time, so a Debug build is Dev even with a stale Info.plist.
/// project.yml also stamps `SQLPilotChannel` into Info.plist, which
/// make-dmg.sh checks before packaging.
enum Channel: String {
  case stable, dev

  #if DEBUG
  static let current = Channel.dev
  #else
  static let current = Channel.stable
  #endif

  /// Matches CFBundleName (project.yml) and APP_NAME in setup.sh, which names the log folder.
  var appName: String { self == .dev ? "SQLPilot Dev" : "SQLPilot" }

  /// The port a new server gets, as in setup.sh. Shown until status reports the real one.
  var port: String { self == .dev ? "14333" : "1433" }

  /// Added to what lives outside the app (~/.sqlserver-mac, the container), as setup.sh does.
  var suffix: String { self == .dev ? "-dev" : "" }
}
