import AppKit

/// Raw values are setup.sh's editor ids and each app's URL scheme.
enum Editor: String, CaseIterable, Identifiable {
  case vscode, cursor

  var id: Self { self }

  var name: String {
    switch self {
    case .vscode: "VS Code"
    case .cursor: "Cursor"
    }
  }

  /// The server text must match the saved connection's (editor-connection.js)
  /// exactly, or the extension opens an empty connection form instead of
  /// connecting. Async, because the plain open() freezes the app until the
  /// editor has launched.
  func open(port: String) async throws {
    let link = "\(rawValue)://ms-mssql.mssql/connect?server=localhost%2C\(port)&database=master&user=sa&authenticationType=SqlLogin"
    guard let url = URL(string: link) else { throw URLError(.badURL) }
    _ = try await NSWorkspace.shared.open(url, configuration: .init())
  }
}
