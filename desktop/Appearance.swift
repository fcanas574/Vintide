import SwiftUI

extension View {
    @ViewBuilder func actionStyle(primary: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if primary { self.buttonStyle(.glassProminent) }
            else { self.buttonStyle(.glass) }
        } else if primary {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    @ViewBuilder func floatingBar() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: .capsule)
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}

struct LauncherTile: View {
    @Environment(\.locale) private var locale
    let item: Launcher
    let existing: Bool
    let installed: Bool
    let install: () -> Void
    let view: () -> Void

    var body: some View {
        DiscoverCard(symbol: item == .steam ? "gamecontroller.fill" : "shield.lefthalf.filled",
                     publisher: item == .steam ? "Valve" : "Vintide",
                     title: item == .epic ? localized("Epic Library") : item.title,
                     colors: item == .steam
                        ? [Color(red: 0.08, green: 0.54, blue: 0.68), Color(red: 0.04, green: 0.10, blue: 0.24)]
                        : [Color(red: 0.53, green: 0.35, blue: 0.84), Color(red: 0.13, green: 0.08, blue: 0.25)]) {
            if item == .epic {
                Button(installed ? localized("Open") : existing ? localized("Continue setup") : localized("Set up Epic…"), action: installed ? view : install).actionStyle()
            } else if installed {
                Button("Open", action: view).actionStyle()
                Button("Reinstall", action: install).actionStyle()
            } else {
                Button(action: install) {
                    Label(existing ? localized("Continue setup") : localized("Install"), systemImage: "arrow.down.circle").padding(.horizontal, 5)
                }.actionStyle()
            }
        }
    }
}

struct DiscoverCard<Actions: View>: View {
    let symbol, publisher, title: String
    let colors: [Color]
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 28, weight: .medium)).frame(height: 36)
            Spacer(minLength: 18)
            Text(publisher).font(.callout).opacity(0.85)
            Text(title).font(.title2.bold()).minimumScaleFactor(0.78).lineLimit(1)
            HStack { actions() }.controlSize(.large).padding(.top, 5)
        }
        .foregroundStyle(.white).padding(20)
        .frame(maxWidth: .infinity, minHeight: 202, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(colors: colors,
                    startPoint: .topTrailing, endPoint: .bottomLeading)
                Canvas { context, size in
                    for index in 0..<16 {
                        let y = CGFloat(index) * 5
                        var curve = Path()
                        curve.move(to: CGPoint(x: 0, y: 36 + y))
                        curve.addCurve(to: CGPoint(x: size.width, y: y - 18),
                            control1: CGPoint(x: size.width * 0.68, y: 135 + y),
                            control2: CGPoint(x: size.width * 0.6, y: y * 1.8))
                        context.stroke(curve, with: .color(.white.opacity(0.15)), lineWidth: 1)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .environment(\.colorScheme, .dark)
    }
}

struct TransferProgress: View {
    @Environment(\.locale) private var locale
    let title: String
    let task: URLSessionTask

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let received = max(0, task.countOfBytesReceived)
            let total = task.countOfBytesExpectedToReceive
            let amount = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            VStack(spacing: 7) {
                Text(title)
                if total > 0 {
                    let fraction = min(1, Double(received) / Double(total))
                    ProgressView(value: fraction)
                    Text(localized("%@ of %@ · %@", amount, ByteCountFormatter.string(fromByteCount: total, countStyle: .file), fraction.formatted(.percent)))
                } else {
                    ProgressView().progressViewStyle(.linear)
                    Text(localized("%@ downloaded", amount))
                }
            }.font(.callout).monospacedDigit()
        }
    }
}

struct RecoverySheet: View {
    let issue: InstallationIssue
    let hasSpace: Bool
    let retry: () -> Void
    let viewSpace: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "arrow.clockwise.circle").font(.system(size: 36)).foregroundStyle(.teal)
            Text(issue.title).font(.title2.bold())
            Text(issue.message).fixedSize(horizontal: false, vertical: true)
            if let details = issue.details {
                DisclosureGroup("Technical details", isExpanded: $expanded) {
                    ScrollView {
                        Text(details).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 105).padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).actionStyle()
                Spacer()
                if hasSpace { Button("View space", action: viewSpace).actionStyle() }
                if issue.canRetry {
                    Button("Try again", action: retry).actionStyle(primary: true).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(26).frame(width: 450)
    }
}

struct DependencySheet: View {
    @Environment(\.locale) private var locale
    let request: LaunchRequest
    let proceed: ([NearbyInstaller]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<URL>()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Extra installers found", systemImage: "shippingbox").font(.title2.bold())
            Text("These files came from the folder containing \(request.app.lastPathComponent). Select only installers you trust. They’ll run in \(request.space) before the app opens.")
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(request.installers) { item in
                        Toggle(isOn: Binding(get: { selection.contains(item.id) }, set: { enabled in
                            if enabled { selection.insert(item.id) } else { selection.remove(item.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline)
                                Text(item.relativePath).font(.caption).foregroundStyle(.secondary)
                                    .textSelection(.enabled).help(item.file.path)
                            }
                        }.toggleStyle(.checkbox)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.frame(height: min(204, CGFloat(request.installers.count * 56 + 24)))
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).actionStyle()
                Spacer()
                Button("Open without installing") { proceed([]) }.actionStyle()
                Button("Install and open") { proceed(request.installers.filter { selection.contains($0.id) }) }
                    .actionStyle(primary: true).disabled(selection.isEmpty)
            }
        }.padding(24).frame(width: 530)
    }
}

struct GenshinCard<Actions: View>: View {
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        DiscoverCard(symbol: "sparkles", publisher: "HoYoverse", title: EpicLibrary.genshinTitle,
                     colors: [Color(red: 0.12, green: 0.65, blue: 0.54),
                              Color(red: 0.02, green: 0.16, blue: 0.22)], actions: actions)
    }
}
