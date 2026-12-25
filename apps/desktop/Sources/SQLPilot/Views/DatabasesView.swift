import SwiftUI

/// The student's databases: open a professor's file, back up, restore, copy a connection string.
struct DatabasesView: View {
  @Environment(ServerModel.self) private var server
  @Environment(DatabasesModel.self) private var databases

  var body: some View {
    Form {
      if case let .working(title) = server.phase {
        Section { Text(title) }
      } else if let done = databases.done {
        Section {
          LabeledContent {
            if let file = done.file {
              Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
          } label: {
            Label { Text(done.message) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
          }
        }
      }
      Section {
        if server.phase == .off {
          LabeledContent("Start the server to see your databases") {
            Button("Start") { server.setRunning(true) }
          }
        } else if !server.isOn {
          Text(server.phase.title).foregroundStyle(.secondary)
        } else if databases.list.isEmpty {
          Text(databases.loaded ? "No databases yet. Drop a .bak or .sql file here." : "Checking…").foregroundStyle(.secondary)
        } else {
          ForEach(databases.list) { DatabaseRow(database: $0) }
        }
      } footer: {
        HStack {
          Button("Open File…") { databases.pickFile() }
          Button("Add Sample") { Task { await databases.addSample() } }
            .disabled(databases.hasSample)
            .help("Microsoft's AdventureWorks practice database, a 200 MB download")
          Spacer()
        }
        .disabled(!server.canToggle)
        .padding(.top, 6)
      }
    }
    .formStyle(.grouped)
    .task(id: server.phase) { await databases.refresh() }
  }
}

struct DatabaseRow: View {
  @Environment(ServerModel.self) private var server
  @Environment(DatabasesModel.self) private var databases
  let database: Database

  var body: some View {
    LabeledContent {
      HStack {
        CopyButton(title: "Copy") { server.copyConnectionString(database: database.name) }
          .help("Copy the connection string for \(database.name)")
          .disabled(!database.isOnline)
        Menu {
          Button("Copy Connection String") { server.copyConnectionString(database: database.name) }
            .disabled(!database.isOnline)
          Button("Open in \(server.editor.name)") { Task { await server.openEditor() } }
            .disabled(!server.canOpenEditor)
          Divider()
          Button("Back Up…") { databases.backUp(database) }
            .disabled(!database.isOnline || !server.canToggle)
          Button("Restore from Backup…") { databases.pickBackup(replacing: database) }
            .disabled(!server.canToggle)
        } label: {
          Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Actions for \(database.name)")
      }
    } label: {
      VStack(alignment: .leading, spacing: 1) {
        Text(database.name).lineLimit(1).truncationMode(.middle)
        Text(database.summary()).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
}

/// Asks which database a script should run in.
struct ScriptSheet: View {
  @Environment(DatabasesModel.self) private var databases
  @Environment(\.dismiss) private var dismiss
  let file: DatabaseFile
  @State private var target: DatabasesModel.ScriptTarget
  private let newName: String

  init(file: DatabaseFile, taken: [String]) {
    self.file = file
    newName = DatabaseFile.freeName(file.databaseName, taken: taken)
    _target = State(initialValue: file.namesDatabase ? .named : .new(newName))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Run \(file.fileName)").font(.headline).lineLimit(1).truncationMode(.middle)
      Picker("Database", selection: $target) {
        Text("The one the script names").tag(DatabasesModel.ScriptTarget.named)
        Text("New database \(newName)").tag(DatabasesModel.ScriptTarget.new(newName))
        ForEach(databases.list.filter(\.isOnline)) { Text($0.name).tag(DatabasesModel.ScriptTarget.existing($0.name)) }
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Run") {
          dismiss()
          Task { await databases.run(file, in: target) }
        }
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 380)
  }
}
