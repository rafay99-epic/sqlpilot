import SwiftUI

/// The menu under the cylinder icon in the menu bar.
struct MenuBarMenu: View {
  @Environment(ServerModel.self) private var model
  @Environment(Updater.self) private var updater
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Text("SQL Server: \(model.phase.title)")
    Divider()
    if model.isOn {
      Button("Stop Server") { model.setRunning(false) }
    } else {
      Button("Start Server") { model.setRunning(true) }
        .disabled(model.phase != .off)
    }
    Button("Open SQL Editor") { Task { await model.openEditor() } }
      .disabled(!model.canOpenEditor)
    Button("Copy Connection String") { model.copyConnectionString() }
    Divider()
    Button("Copy Problem Report") { model.copyProblemReport() }
    Button("Show Today's Log") { NSWorkspace.shared.open(Log.file(for: .now)) }
    Divider()
    if let release = updater.available {
      Button("Update to SQLPilot \(release.version)") { updater.install() }
        .disabled(model.phase.isBusy)
    }
    Button("Show Window") {
      openWindow(id: "main")
      NSApp.activate(ignoringOtherApps: true)
    }
    Button("Quit \(Channel.current.appName)") { NSApp.terminate(nil) }
      .keyboardShortcut("q")
  }
}
