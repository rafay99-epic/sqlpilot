import SwiftUI

/// A newer SQLPilot is out: one button installs it and reopens the app.
struct UpdateSection: View {
  @Environment(ServerModel.self) private var model
  @Environment(Updater.self) private var updater
  let release: Updater.Release

  var body: some View {
    Section {
      HStack(spacing: 10) {
        Image(systemName: "arrow.down.circle.fill")
          .foregroundStyle(.tint)
          .imageScale(.large)
        VStack(alignment: .leading, spacing: 2) {
          Text("SQLPilot \(release.version) is available").font(.headline)
          Text("Quits, updates and reopens. The database keeps running.").foregroundStyle(.secondary)
        }
        Spacer()
        Button("Update") { updater.install() }
          .buttonStyle(.borderedProminent)
          .disabled(model.phase.isBusy)
      }
      .padding(.vertical, 2)
    }
  }
}
