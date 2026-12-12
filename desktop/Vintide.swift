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
    private let catalogID = "@catalog"
    @State private var selected: String? = "@catalog"
    @State private var setup = false
    @State private var setupMessage = ""
    @State private var setupTask: Task<Void, Never>?
    @State private var pending: Launcher?
    @State private var search = ""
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
                Label("Discover", systemImage: "square.grid.2x2").tag(catalogID)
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
                        Button("Set Up Wine…") { setupMessage = ""; setup = true }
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
            if let selected, selected != catalogID {
                applications(selected)
            } else { catalog }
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
        .task {
            await reload()
            if wine.isEmpty && FileManager.default.isExecutableFile(atPath: ManagedWine.path) {
                wine = ManagedWine.path
            }
            do { _ = try await execute(["doctor"], wine: wine) }
            catch { setup = true }
        }
        .sheet(isPresented: $setup) { onboarding.interactiveDismissDisabled(activity != nil) }
        .alert("Install launcher", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button("Install") { install(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            let action = bottles.contains(item.rawValue) ? "Use the existing" : "Create a new"
            Text("\(action) “\(item.rawValue)” bottle. Vintide downloads missing Microsoft Visual C++ runtimes (x86 and x64), then \(item.rawValue). Follow each installer and keep the default folder.")
        }
        .task(id: revision) {
            apps = []
            scanning = false
            guard let selected, selected != catalogID else { return }
            scanning = true
            do {
                let result = try await execute(["apps", selected], wine: wine)
                guard !Task.isCancelled else { return }
                let paths = result.components(separatedBy: .newlines).filter { !$0.isEmpty }
                if let launcher = Launcher(rawValue: selected) {
                    apps = paths.sorted { lhs, rhs in
                        lhs.lowercased().hasSuffix("/" + launcher.executable) &&
                        !rhs.lowercased().hasSuffix("/" + launcher.executable)
                    }
                } else { apps = paths }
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

    private var onboarding: some View {
        VStack(spacing: 16) {
            if let logo = Bundle.main.image(forResource: "logo.svg") {
                Image(nsImage: logo).resizable().frame(width: 84, height: 84)
            }
            Text("Set up Wine").font(.largeTitle.bold())
            Text("Wine runs Windows software on your Mac. Install a private copy for Vintide or select one you already use.")
            Text("Wine Stable 11.0 · 185 MB download\nApple Silicon requires Rosetta.").foregroundStyle(.secondary)
            if !setupMessage.isEmpty { Text(setupMessage).foregroundStyle(.red).textSelection(.enabled) }
            if let activity {
                ProgressView(activity)
                Button("Cancel") { setupTask?.cancel() }
            }
            else {
                Button("Install Wine") { configureWine(nil) }.buttonStyle(.borderedProminent).controlSize(.large)
                Button("Choose Wine Executable…") { chooseWine() }
                Button("Later") { setup = false }.buttonStyle(.plain)
            }
        }.multilineTextAlignment(.center).padding(36).frame(width: 460)
    }

    private func configureWine(_ candidate: String?) {
        setup = true
        setupMessage = ""
        activity = candidate == nil ? "Downloading and verifying Wine…" : "Checking Wine…"
        setupTask = Task {
            defer { activity = nil; setupTask = nil }
            do {
                let path: String
                if let candidate { path = candidate }
                else { path = try await ManagedWine.install() }
                _ = try await execute(["doctor"], wine: path)
                try Task.checkCancellation()
                wine = path
                setup = false
            } catch { setupMessage = Task.isCancelled ? "" : error.localizedDescription }
        }
    }

    private var catalog: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Discover").font(.largeTitle.bold())
                TextField("Search game launchers", text: $search).textFieldStyle(.roundedBorder)
                let results = Launcher.allCases.filter { search.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(search) }
                if results.isEmpty { Text("No launchers match this search.").foregroundStyle(.secondary) }
                ForEach(results) { item in
                    HStack(spacing: 16) {
                        Image(systemName: item == .steam ? "gamecontroller.fill" : "shield.lefthalf.filled")
                            .font(.system(size: 28)).foregroundStyle(.white).frame(width: 64, height: 64)
                            .background((item == .steam ? Color.blue : Color.indigo).gradient, in: RoundedRectangle(cornerRadius: 15))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.rawValue).font(.title3.bold())
                            Text(item == .steam ? "Valve · EXE" : "Epic Games · MSI")
                            Text("Includes Visual C++ setup").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if bottles.contains(item.rawValue) {
                            Button("View") { selected = item.rawValue }
                        }
                        Button(bottles.contains(item.rawValue) ? "Reinstall" : "Install") { pending = item }
                            .buttonStyle(.borderedProminent)
                    }.padding(16).background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                }
                Divider()
                Text("Bring your own app").font(.headline)
                Text("Run an EXE, MSI or Windows shortcut (.lnk) in a bottle.").foregroundStyle(.secondary)
                HStack {
                    newBottle
                    if !bottles.isEmpty {
                        Menu("Run File in…") {
                            ForEach(bottles, id: \.self) { bottle in
                                Button(bottle) { selected = bottle; chooseFile(bottle) }
                            }
                        }.fixedSize()
                    }
                }
            }.padding(28)
        }.disabled(activity != nil)
    }

    private func install(_ item: Launcher) {
        activity = "Checking Wine…"
        Task {
            defer { activity = nil }
            do { _ = try await execute(["doctor"], wine: wine) }
            catch { setupMessage = ""; setup = true; return }
            do {
                try await item.install(run: { try await execute($0, wine: wine) },
                                       progress: { message in await MainActor.run { activity = message } })
                await reload(prefer: item.rawValue)
            } catch {
                notice = (activity ?? item.rawValue) + "\n" + error.localizedDescription
                await reload()
            }
        }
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
            configureWine(url.path)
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
            selected = prefer ?? selected.flatMap { ($0 == catalogID || bottles.contains($0)) ? $0 : nil } ?? catalogID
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
