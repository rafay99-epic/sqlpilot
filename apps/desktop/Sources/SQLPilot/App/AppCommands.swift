import SwiftUI

/// Menu bar menus: About, a Server menu with every action, and Help.
struct AppCommands: Commands {
  let model: ServerModel
  let updater: Updater
  @Environment(\.openWindow) private var openWindow

  private static let developerURL = URL(string: "https://rafay99.com")!

  var body: some Commands {
    CommandGroup(replacing: .appInfo) {
      Button("About \(Channel.current.appName)") { openWindow(id: "about") }
      Button("Check for Updates…") {
        Task { await updater.checkAndReport(canInstall: !model.phase.isBusy) }
      }
      .disabled(!Updater.isEnabled || updater.status == .checking)
    }
    CommandGroup(replacing: .newItem) {}

    CommandMenu("Server") {
      Button("Start Server") { model.setRunning(true) }
        .keyboardShortcut("s", modifiers: [.command, .shift])
        .disabled(model.phase != .off)
      Button("Stop Server") { model.setRunning(false) }
        .keyboardShortcut("x", modifiers: [.command, .shift])
        .disabled(model.phase != .on)
      Divider()
      Button("Open SQL Editor") { Task { await model.openEditor() } }
        .keyboardShortcut("o")
        .disabled(!model.canOpenEditor)
      Button("Copy Connection String") { model.copyConnectionString() }
        .keyboardShortcut("c", modifiers: [.command, .shift])
      Divider()
      Button("Check Again") { Task { await model.refresh() } }
        .keyboardShortcut("r")
        .disabled(model.phase.isBusy)
      Button("Repair") { Task { await model.setup() } }
        .disabled(model.phase.isBusy)
    }

    CommandGroup(replacing: .help) {
      Button("Copy Problem Report") { model.copyProblemReport() }
      Button("Show Today's Log") { NSWorkspace.shared.open(Log.file(for: .now)) }
      Button("Open Logs Folder") { NSWorkspace.shared.open(Log.folder) }
      Divider()
      Link("Developer Website", destination: Self.developerURL)
    }
  }
}
