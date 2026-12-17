import SwiftUI

struct AppSettings: View {
    @EnvironmentObject private var alloy: AlloyUpdates
    @AppStorage(AlloyUpdates.automaticKey) private var automaticAlloy = true
    @EnvironmentObject private var installer: SignedUpdater
    @AppStorage(SignedUpdater.downloadKey) private var autoDownload = true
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
                if SignedUpdater.supported {
                    Toggle("Download updates automatically", isOn: $autoDownload)
                    Text("Downloaded updates install when you quit Vintide.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Check GitHub once a day. You choose when to download and install updates.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(verbatim: "Vintide " + AppRelease.current).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { Task { await updates.check() } }
                        .disabled(updates.status == .checking || installer.stage == .downloading || installer.stage == .ready)
                }
                switch updates.status {
                case .idle: EmptyView()
                case .checking: ProgressView("Checking for updates…").controlSize(.small)
                case .failed: Text("Couldn’t check for updates. Try again later.").foregroundStyle(.secondary)
                case .current: Label("Vintide is up to date.", systemImage: "checkmark.circle").foregroundStyle(.green)
                case .available(let version): ReleaseLink(version: version)
                }
            }
            if Engine.available.contains(.alloy) {
                Section("Alloy") {
                    Toggle("Automatically update Alloy", isOn: $automaticAlloy)
                    Text("Checks daily and updates idle spaces. Choose a version in a space to keep it.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if Engine.alloy.installed {
                        HStack {
                            if alloy.checking { ProgressView().controlSize(.small) }
                            Text(alloy.status.isEmpty ? Alloy.current.title : alloy.status)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Check now") { Task { await alloy.check() } }.disabled(alloy.checking)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 530, height: 560)
    }
}

struct ReleaseLink: View {
    @Environment(\.locale) private var locale
    @EnvironmentObject private var alloy: AlloyUpdates
    @AppStorage(AlloyUpdates.automaticKey) private var automaticAlloy = true
    @EnvironmentObject private var installer: SignedUpdater
    @State private var showDetails = false
    let version: String
    var body: some View {
        HStack {
            switch installer.stage {
            case .ready:
                Text(localized("Vintide %@ will install on quit.", installer.version ?? version))
                Spacer()
                Button("Restart now") { installer.restartNow() }.disabled(installer.busy)
            case .downloading:
                ProgressView().controlSize(.small)
                Text(localized("Downloading %@…", "Vintide " + version))
                Spacer()
            case .idle, .failed:
                if installer.stage == .failed {
                    if installer.failureDetails.isEmpty {
                        Text("Update failed.")
                    } else {
                        Button { showDetails = true } label: {
                            Label("Update failed.", systemImage: "info.circle")
                        }
                        .help("Technical details")
                        .alert("Update failed.", isPresented: $showDetails) {
                            Button("OK") {}
                        } message: {
                            Text(verbatim: installer.failureDetails)
                        }
                    }
                    Spacer()
                    Button("Try again") { installer.download(version) }
                } else {
                    Text(localized("Vintide %@ is available.", version)).fontWeight(.medium)
                    Spacer()
                    if SignedUpdater.supported {
                        Button("Download update") { installer.download(version) }
                    }
                }
            }
            if installer.stage == .failed {
                Link("Download ZIP", destination: URL(string: "https://github.com/fcanas574/Vintide/releases/download/v\(version)/Vintide-\(version)-macOS-arm64.zip")!)
            } else {
                Link("View release", destination: URL(string: "https://github.com/fcanas574/Vintide/releases/tag/v" + version)!)
            }
        }
    }
}
