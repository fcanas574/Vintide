import SwiftUI

struct AppSettings: View {
    @ObservedObject var updates: AppUpdates
    @Binding var automatic: Bool
    @Binding var language: String

    var body: some View {
        Form {
            Section("Language") {
                Picker("App language", selection: $language) {
                    Text("Follow macOS").tag("")
                    ForEach(AppLanguage.choices, id: \.self) { code in
                        Text(verbatim: AppLanguage.name(code)).tag(code)
                    }
                }
            }
            Section("App updates") {
                Toggle("Automatically check for updates", isOn: $automatic)
                Text("Check GitHub once a day. You choose when to download and install updates.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(verbatim: "Vintide " + AppRelease.current).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { Task { await updates.check() } }
                        .disabled(updates.status == .checking)
                }
                switch updates.status {
                case .idle: EmptyView()
                case .checking: ProgressView("Checking for updates…").controlSize(.small)
                case .failed: Text("Couldn’t check for updates. Try again later.").foregroundStyle(.secondary)
                case .current: Label("Vintide is up to date.", systemImage: "checkmark.circle").foregroundStyle(.green)
                case .available(let version): ReleaseLink(version: version)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 360)
    }
}

struct ReleaseLink: View {
    @Environment(\.locale) private var locale
    let version: String
    var body: some View {
        HStack {
            Text(localized("Vintide %@ is available.", version)).fontWeight(.medium)
            Spacer()
            Link("View release", destination: URL(string: "https://github.com/fcanas574/Vintide/releases/tag/v" + version)!)
        }
    }
}
