import SwiftUI

/// The installed app: Server and Databases tabs. A .bak or .sql file can be
/// dropped on either.
struct MainView: View {
  enum Tab: String, CaseIterable { case server = "Server", databases = "Databases" }

  @Environment(ServerModel.self) private var server
  @Environment(DatabasesModel.self) private var databases
  @State private var tab = Tab.server
  @State private var dropping = false

  var body: some View {
    @Bindable var databases = databases
    VStack(spacing: 0) {
      switch tab {
      case .server: DashboardView()
      case .databases: DatabasesView().padding(.top, 34)
      }
    }
    // In the empty strip above the header, so the Server screen keeps its place.
    .overlay(alignment: .top) {
      Picker("Section", selection: $tab) {
        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
      .padding(.top, 2)
    }
    .overlay { if dropping { DropHint() } }
    .dropDestination(for: URL.self) { urls, _ in
      guard let url = urls.first, server.canToggle else { return false }
      tab = .databases
      Task { await databases.open(url) }
      return true
    } isTargeted: { dropping = $0 && server.canToggle }
    .sheet(item: $databases.script) { ScriptSheet(file: $0, taken: databases.list.map(\.name)) }
    .alert("That didn't work", isPresented: isSet($databases.failure), presenting: databases.failure) { _ in
      Button("OK") {}
    } message: { Text($0) }
    .alert(
      databases.clash.map { $0.freeName == nil ? "Replace \($0.existing.name)?" : "\($0.existing.name) already exists" } ?? "",
      isPresented: isSet($databases.clash), presenting: databases.clash
    ) { clash in
      if let name = clash.freeName {
        Button("Keep Both") { Task { await databases.restore(clash.file, as: name) } }
      }
      Button("Replace", role: .destructive) { Task { await databases.restore(clash.file, as: clash.existing.name, replacing: true) } }
      Button("Cancel", role: .cancel) {}
    } message: { clash in
      Text(clash.message)
    }
  }

  private func isSet<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
  }
}

private struct DropHint: View {
  var body: some View {
    VStack(spacing: 6) {
      Text("Drop to open").font(.title2.weight(.semibold))
      Text("Works with .bak and .sql files")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.background.opacity(0.92))
    .border(Color.accentColor, width: 3)
    .allowsHitTesting(false)
  }
}
