import AppKit

/// The SQL editor: VS Code or Cursor, each set up by setup.sh with Microsoft's
/// SQL Server extension and the saved "Local SQL Server" profile. Raw values
/// are setup.sh's editor ids and each app's URL scheme.
enum Editor: String, CaseIterable, Identifiable {
  case vscode, cursor

  var id: Self { self }

  var name: String {
    switch self {
    case .vscode: "VS Code"
    case .cursor: "Cursor"
    }
  }

  /// Opens the editor, connects with the saved profile and focuses its
  /// Object Explorer.
  func open(port: String) {
    let link = "\(rawValue)://ms-mssql.mssql/connect?server=localhost%2C\(port)&database=master&user=sa&authenticationType=SqlLogin"
    if let url = URL(string: link) { NSWorkspace.shared.open(url) }
  }
}
