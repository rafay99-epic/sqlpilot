import AppKit
import SwiftUI

@main
struct SQLPilotApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  // SwiftUI creates the App once, so the model lives for the process.
  @State private var model: ServerModel
  @State private var databases: DatabasesModel
  @State private var updater = Updater()

  init() {
    let model = ServerModel()
    _model = State(initialValue: model)
    _databases = State(initialValue: DatabasesModel(server: model))
    // Unit tests host the app; keep their launches out of the student's log.
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
    CrashReporter.install()
    Log.pruneOld()
    Log.info("\(Channel.current.appName) \(AppVersion.display) launched on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
  }

  var body: some Scene {
    // Window, not WindowGroup: one main window, no ⌘N duplicates.
    Window(Channel.current.appName, id: "main") {
      ContentView()
        .environment(model)
        .environment(updater)
        .environment(databases)
        .task {
          updater.startChecking()
          await model.refreshIfIdle()
          await model.upgradeIfUpdated()
          await model.prepareEditors()
        }
        // Re-check whenever the student comes back to the app.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
          Task {
            await model.refreshIfIdle()
            await databases.refresh()
            await model.prepareEditors()
          }
        }
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .commands { AppCommands(model: model, updater: updater) }

    Window("About \(Channel.current.appName)", id: "about") {
      AboutView()
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)

    // Static icon per state; it only changes when the server does.
    MenuBarExtra {
      MenuBarMenu().environment(model).environment(updater)
    } label: {
      Image(systemName: model.isOn ? "cylinder.fill" : "cylinder")
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    MoveToApplications.offerIfNeeded()
  }

  func applicationWillTerminate(_ notification: Notification) {
    Log.info("\(Channel.current.appName) quit")
    CrashReporter.markCleanExit()
  }

  /// Closing the window leaves the menu bar item running.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
