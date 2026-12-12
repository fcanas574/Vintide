import SwiftUI
import UniformTypeIdentifiers

private struct CommandError: LocalizedError {
    let errorDescription: String?
}

private func execute(_ args: [String], wine: String) async throws -> String {
    try await Task.detached {
        let process = Process()
        guard let cli = Bundle.main.url(forResource: "vintide", withExtension: nil) else {
            throw CommandError(errorDescription: "Vintide is missing its command line tool. Rebuild the app.")
        }
        process.executableURL = cli
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        if !wine.isEmpty { env["VINTIDE_WINE"] = wine }
        process.environment = env

        // Wine children can keep inherited pipes open even after the launcher exits.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: log, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        process.waitUntilExit()
        let reader = try FileHandle(forReadingFrom: log)
        defer { try? reader.close() }
        if process.terminationStatus != 0 {
            let length = try reader.seekToEnd()
            try reader.seek(toOffset: length > 8192 ? length - 8192 : 0)
        } else if args.first == "run" || args.first == "config" {
            return ""
        }
        let output = String(decoding: try reader.readToEnd() ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .newlines)
        guard process.terminationStatus == 0 else {
            throw CommandError(errorDescription: output.isEmpty
                ? "The command exited with status \(process.terminationStatus)." : String(output.suffix(1800)))
        }
        return output
    }.value
}

@main
struct Vintide: App {
    var body: some Scene {
        Window("Vintide", id: "library") {
            Library()
                .frame(minWidth: 740, minHeight: 470)
                .tint(.teal)
        }
        .defaultSize(width: 920, height: 600)
    }
}

struct Library: View {
    @AppStorage("winePath") private var wine = ""
    @State private var bottles: [String] = []
    @State private var selected: String?
    @State private var apps: [String] = []
    @State private var query = ""
    @State private var creating = false
    @State private var name = ""
    @State private var notice: String?
    @State private var activity: String?
    @State private var running = 0
    @State private var scanning = false
    @State private var revision = 0

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                Section("Bottles") {
                    ForEach(bottles, id: \.self) { bottle in
                        Label(bottle, systemImage: "shippingbox").tag(bottle)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                    newBottle.keyboardShortcut("n")
                    Menu {
                        Button("Check Wine") { perform("Checking Wine", ["doctor"]) }
                        Button("Choose Wine Executable…") { chooseWine() }
                        if !wine.isEmpty {
                            Button("Use Default Wine") { wine = "" }
                        }
                    } label: {
                        Label("Wine Runtime", systemImage: "gearshape")
                    }
                    .menuStyle(.borderlessButton)
                    .disabled(activity != nil)
                    .help(wine.isEmpty ? "Use Wine from the environment" : wine)
                }
                .padding()
            }
            .navigationSplitViewColumnWidth(min: 165, ideal: 205)
        } detail: {
            if let selected {
                applications(selected)
            } else {
                VStack(spacing: 16) {
                    if let logo = Bundle.main.image(forResource: "logo.svg") {
                        Image(nsImage: logo).resizable().scaledToFit().frame(width: 104, height: 104)
                    }
                    Text("Vintide").font(.largeTitle.bold())
                    Text(bottles.isEmpty
                         ? "Create a bottle to give your Windows apps their own C: drive and settings."
                         : "Select a bottle to browse its apps.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 290)
                    newBottle.buttonStyle(.borderedProminent).controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if activity != nil || running > 0 {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(activity ?? "Running Windows apps (\(running))").lineLimit(1)
                    Spacer()
                }.padding(10).background(.bar)
            }
        }
        .task { await reload() }
        .task(id: revision) {
            apps = []
            scanning = false
            guard let selected else { return }
            scanning = true
            do {
                let result = try await execute(["apps", selected], wine: wine)
                guard !Task.isCancelled else { return }
                apps = result.components(separatedBy: .newlines).filter { !$0.isEmpty }
            } catch {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
            }
            scanning = false
        }
        .onChange(of: selected) { _ in
            apps = []
            query = ""
            revision += 1
        }
        .alert("New Bottle", isPresented: $creating) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { perform("Creating \(name)…", ["create", name]) }
                .disabled(name.isEmpty)
        } message: {
            Text("Use a short name like Studio or Games.")
        }
        .alert("Vintide", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        } message: { Text(notice ?? "") }
    }

    private var newBottle: some View {
        Button { name = ""; creating = true } label: {
            Label("New Bottle", systemImage: "plus.circle")
        }.disabled(activity != nil)
    }

    private func applications(_ bottle: String) -> some View {
        let matches = apps.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(bottle).font(.largeTitle.bold()).lineLimit(1)
                Spacer()
                Button("Configure") { perform("Configuring \(bottle)", ["config", bottle]) }
                Button("Run File…") { chooseFile(bottle) }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
            HStack {
                TextField("Filter applications", text: $query).textFieldStyle(.roundedBorder)
                Button { Task { await reload() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.keyboardShortcut("r")
            }
            if scanning {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if matches.isEmpty {
                Text(apps.isEmpty ? "Use Run File to open a Windows installer or application." : "No matching apps.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(matches, id: \.self) { path in
                    let file = URL(fileURLWithPath: path)
                    HStack(spacing: 12) {
                        Image(systemName: "app.dashed").font(.title).foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.lastPathComponent).font(.headline)
                            Text(file.deletingLastPathComponent().path).font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Run") { launch(bottle, file) }
                    }.padding(.vertical, 6)
                }.listStyle(.inset)
            }
        }.padding(24).disabled(activity != nil)
    }

    private func chooseWine() {
        let panel = NSOpenPanel()
        panel.prompt = "Select Wine"
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            wine = url.path
            perform("Checking Wine", ["doctor"])
        }
    }

    private func chooseFile(_ bottle: String) {
        let panel = NSOpenPanel()
        panel.prompt = "Run"
        panel.allowedContentTypes = ["exe", "msi", "lnk"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { launch(bottle, url) }
    }

    private func launch(_ bottle: String, _ file: URL) {
        running += 1
        Task {
            defer { running -= 1 }
            do {
                _ = try await execute(["run", bottle, file.path], wine: wine)
                if selected == bottle { revision += 1 }
            } catch { notice = error.localizedDescription }
        }
    }

    private func reload(prefer: String? = nil) async {
        do {
            bottles = try await execute(["list"], wine: wine).split(separator: "\n").map(String.init)
            selected = prefer ?? selected.flatMap { bottles.contains($0) ? $0 : nil } ?? bottles.first
            revision += 1
        } catch { notice = error.localizedDescription }
    }

    private func perform(_ title: String, _ args: [String]) {
        guard activity == nil else { return }
        activity = title
        Task {
            defer { activity = nil }
            do {
                let output = try await execute(args, wine: wine)
                if args.first == "doctor" { notice = output }
                else { await reload(prefer: args.first == "create" ? args.last : nil) }
            } catch { notice = error.localizedDescription }
        }
    }
}
