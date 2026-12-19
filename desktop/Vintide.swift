import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

private enum MicrophoneAccess {
    // Request microphone permission from the app bundle before Wine spawns
    // child processes, so macOS TCC prompts cleanly rather than behind a game.
    static func requestIfNeeded() async {
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        else { return }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
    }
}

private func execute(_ args: [String], wine: String, creatingGenshin: Bool = false,
                     serviceLog: WineServiceLog? = nil) async throws -> String {
    let arm = wine == GenshinARM.binary.path
    if !arm, args.count >= 3, args.first == "run" || (args.first == "exec" && args[2] == "start"),
       let space = try? SpaceStorage.checkedSpace(args[1]) {
        // Older/custom engines may lack reg.exe. Never block a launch on this preference.
        try? await MouseRecovery.prepare(space) { command in
            try await execute(["exec", args[1]] + command, wine: wine, serviceLog: serviceLog)
        }
    }
    return try await Task.detached {
        let process = Process()
        guard let cli = Bundle.main.url(forResource: "vintide", withExtension: nil) else {
            throw SetupError(localized("Vintide is missing a required file. Please reinstall the app."))
        }
        process.executableURL = cli
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        if !wine.isEmpty { env["VINTIDE_WINE"] = wine }
        if args.first == "create", wine == Engine.alloy.path {
            env["WINEDLLOVERRIDES"] = "mscoree,mshtml="
        }
        if wine == Engine.sikarugir.path {
            try GraphicsStore.configure(&env, args: args, creatingGenshin: creatingGenshin)
        }
        if arm {
            guard args.count >= 2 else { throw SetupError(localized("Cannot identify this space.")) }
            env["VINTIDE_HOME"] = try GenshinARM.home(for: args[1]).path
            env["WINEESYNC"] = "1"
            env["WINEDLLOVERRIDES"] = "mscoree,mshtml="
        }
        process.environment = env

        // Wine children can keep inherited pipes open even after the launcher exits.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: log, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        process.standardOutput = handle
        process.standardError = serviceLog?.writer ?? handle
        try process.run()
        process.waitUntilExit()
        let reader = try FileHandle(forReadingFrom: log)
        defer { try? reader.close() }
        if process.terminationStatus != 0 {
            let length = try reader.seekToEnd()
            if args.first == "run", args.count >= 3, args[2].lowercased().hasSuffix("/genshinimpact.exe") {
                // Early loader errors can scroll out of the tail during crash reporting.
                // Bound both reads even if a child is still writing to the log.
                let chunk: UInt64 = 64 * 1024
                try reader.seek(toOffset: 0)
                var data = try reader.read(upToCount: Int(min(length, chunk))) ?? Data()
                if length > chunk {
                    if length > 2 * chunk { data.append(10) }
                    try reader.seek(toOffset: max(chunk, length - chunk))
                    data.append(try reader.read(upToCount: Int(chunk)) ?? Data())
                }
                throw CommandError(details: "Exit status \(process.terminationStatus)\n" + String(decoding: data, as: UTF8.self))
            }
            try reader.seek(toOffset: length > 8192 ? length - 8192 : 0)
        } else if args.first == "run" || args.first == "config" {
            return ""
        }
        let output = String(decoding: try reader.readToEnd() ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .newlines)
        guard process.terminationStatus == 0 else {
            throw CommandError(details: "Exit status \(process.terminationStatus)\n\(output.suffix(1800))")
        }
        return output
    }.value
}

@main
struct Vintide: App {
    @NSApplicationDelegateAdaptor(MouseMonitor.self) private var mouseMonitor

    @StateObject private var alloyUpdates = AlloyUpdates()
    @AppStorage(AlloyUpdates.automaticKey) private var automaticAlloy = true
    @StateObject private var installer = SignedUpdater()
    @AppStorage(SignedUpdater.downloadKey) private var autoDownload = true
    @StateObject private var updates = AppUpdates()
    @AppStorage(AppUpdates.automaticKey) private var automatic = true
    @AppStorage(AppLanguage.key) private var language = ""

    var body: some Scene {
        Window("Vintide", id: "library") {
            Library()
                .safeAreaInset(edge: .top) {
                    if case .available(let version) = updates.status, !updates.dismissed {
                        HStack(spacing: 16) {
                            ReleaseLink(version: version)
                            Button("Later") { updates.dismissed = true }.actionStyle()
                        }.padding(12).floatingBar().padding(.horizontal)
                    }
                }
                .environmentObject(installer)
                .environmentObject(alloyUpdates)
                .environment(\.locale, AppLanguage.locale(language))
                .onChange(of: installer.stage) { if $0 == .ready { updates.dismissed = false } }
                .onChange(of: updates.status) { status in
                    if case .available(let version) = status, autoDownload { installer.download(version) }
                }
                .onChange(of: autoDownload) { enabled in
                    if enabled, case .available(let version) = updates.status { installer.download(version) }
                }
                .task(id: automaticAlloy) {
                    if automaticAlloy { await alloyUpdates.monitor() }
                }
                .task(id: automatic) {
                    if automatic { await updates.monitor() }
                }
                .frame(minWidth: 740, minHeight: 470)
                .tint(.teal)
        }
        .defaultSize(width: 920, height: 600)

        Settings {
            AppSettings(updates: updates, automatic: $automatic, language: $language)
                .environmentObject(installer)
                .environmentObject(alloyUpdates)
                .environment(\.locale, AppLanguage.locale(language))
                .tint(.teal)
        }
    }
}

struct Library: View {
    @EnvironmentObject private var alloyUpdates: AlloyUpdates
    @EnvironmentObject private var updater: SignedUpdater
    private var working: Bool {
        activity != nil || running > 0 || setupTask != nil || epicSession.task != nil || genshinSession.task != nil
    }
    @Environment(\.locale) private var locale
    @AppStorage("winePath") private var wine = ""
    @State private var bottles: [String] = []
    private let compatibilityID = "@compatibility"
    @State private var compatibilitySearch = ""
    private let catalogID = "@catalog"
    @State private var selected: String? = "@catalog"
    @State private var engine = Engine.available.first ?? .stable
    @AppStorage("welcomeSeen") private var welcomeSeen = false
    @State private var epicLibrary: EpicLibrary?
    @State private var genshinLibrary: EpicLibrary?
    @StateObject private var genshinSession = EpicSession()
    @State private var removingStandalone = false
    @StateObject private var epicSession = EpicSession()
    @State private var showEpicGames = true
    @State private var guided = false
    @State private var firstFile: URL?
    @State private var firstLauncher: Launcher?
    @State private var engineSpace: String?
    @State private var setupGame: Compatibility.Game?
    @State private var installingLauncher = false
    @State private var setup = false
    @State private var setupMessage = ""
    @State private var download: URLSessionTask?
    @State private var setupTask: Task<Void, Never>?
    @State private var removal: String?
    @State private var gameRemoval: (id: String, title: String)?
    @State private var review: LaunchRequest?
    @State private var incomingFile: URL?
    @State private var fileAfterCreate: URL?
    @State private var installedSteam: URL?
    @State private var issue: InstallationIssue?
    @State private var steamExecutable: URL?
    private var epicNeedsSetup: Bool { epicLibrary?.needsSetup == true }
    @State private var pending: Launcher?
    @State private var search = ""
    @State private var apps: [LibraryApp] = []
    @State private var executables: [LibraryApp] = []
    @State private var showAllFiles = false
    @State private var query = ""
    @State private var creating = false
    @State private var name = ""
    @State private var notice: String?
    @State private var genshinFailure: (space: String, message: String, recovery: CommandError.GenshinRecovery)?
    @State private var activity: String?
    @State private var installerWindow: NSRunningApplication?
    @State private var running = 0
    @State private var scanning = false
    @State private var revision = 0
    @State private var engineReady = false
    @State private var graphicsWarning: (space: String, play: () -> Void)?
    @State private var graphicsTarget: GraphicsTarget?
    @State private var initialCheckFinished = false

    private var libraryContent: some View {
        NavigationSplitView {
            List(selection: $selected) {
                Label("Discover", systemImage: "square.grid.2x2").tag(catalogID)
                Label("Compatibility", systemImage: "chart.bar.xaxis").tag(compatibilityID)
                Section("My spaces") {
                    ForEach(bottles, id: \.self) { bottle in
                        Label(Launcher.spaceTitle(bottle), systemImage: bottle == genshinLibrary?.spaceName ? "sparkles" : bottle == EpicLibrary.space ? "shield" : "shippingbox").tag(bottle)
                            .contextMenu { deleteButton(bottle) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                    HStack {
                        Text(verbatim: "Vintide " + AppRelease.current)
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if #available(macOS 14, *) {
                            SettingsLink { Image(systemName: "slider.horizontal.3") }
                                .buttonStyle(.plain).help("Settings").accessibilityLabel("Settings")
                        }
                    }
                    newBottle.keyboardShortcut("n")
                    Menu {
                        Button("Guided setup…") { welcome() }
                        Button("Choose default engine…") { showSetup() }
                        Button("Check engine") { perform(localized("Checking engine…"), ["doctor"]) }
                        Button("Choose a local Wine file…") { chooseWine() }
                        if !wine.isEmpty {
                            Button("Use system Wine") { configureWine("") }
                        }
                    } label: {
                        Label(engineName, systemImage: "gearshape")
                    }
                    .menuStyle(.borderlessButton)
                    .disabled(activity != nil || running > 0)
                    .help("Choose how Windows apps run")
                }
                .padding()
            }
            .navigationSplitViewColumnWidth(min: 165, ideal: 205)
        } detail: {
            if selected == compatibilityID {
                CompatibilityView(search: $compatibilitySearch, installed: readyLibraries) { launcher in
                    if readyLibraries.contains(launcher) {
                        viewSpace(launcher.rawValue)
                    } else if activity == nil {
                        requestInstall(launcher)
                    } else {
                        notice = localized("Finish the current setup before installing another launcher.")
                    }
                }
            } else if let selected, selected != catalogID {
                applications(selected)
            } else { catalog }
        }
        .safeAreaInset(edge: .bottom) {
            if let library = genshinLibrary, genshinSession.downloading != nil,
               selected != library.spaceName || showAllFiles {
                Button { viewSpace(library.spaceName) } label: {
                    Label(genshinSession.status, systemImage: "arrow.down.circle")
                }.actionStyle().padding(8)
            }
            if (selected != EpicLibrary.space || !showEpicGames || showAllFiles) && epicSession.downloading != nil {
                Button { viewSpace(EpicLibrary.space) } label: {
                    Label(epicSession.status, systemImage: "arrow.down.circle")
                }.actionStyle().padding(8)
            }
            if !setup && (activity != nil || running > 0) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(activity ?? localized("Running Windows apps (%d)", running)).lineLimit(2)
                    Spacer()
                    if let installerWindow, !installerWindow.isTerminated {
                        Button("Show installer") {
                            installerWindow.unhide()
                            installerWindow.activate(options: [.activateAllWindows])
                        }.actionStyle()
                    }
                }.padding(.horizontal, 16).padding(.vertical, 10).floatingBar().padding(12)
            }
        }
        .onChange(of: working) { updater.busy = $0; alloyUpdates.busy = $0 }
        .task {
            defer { initialCheckFinished = true }
            await reload()
            if bottles.isEmpty && (!welcomeSeen || (incomingFile != nil && wine.isEmpty)) {
                if !wine.isEmpty && (!Engine.available.isEmpty || !Engine.allCases.contains(where: { $0.path == wine })) {
                    engineReady = (try? await execute(["doctor"], wine: wine)) != nil
                }
                welcome()
                return
            }
            if wine.isEmpty && bottles.isEmpty {
                if let installed = Engine.options(for: nil).first(where: { $0.installed }) {
                    wine = installed.path
                } else {
                    return
                }
            }
            if Engine.available.isEmpty && Engine.allCases.contains(where: { $0.path == wine }) {
                showSetup()
                return
            }
            do { _ = try await execute(["doctor"], wine: wine); engineReady = true }
            catch { showSetup() }
        }
        .onOpenURL { url in
            guard url.isFileURL, ["exe", "msi", "lnk"].contains(url.pathExtension.lowercased()) else { return }
            if activity != nil || review != nil {
                notice = localized("Finish the current setup, then open this file again.")
            } else {
                incomingFile = url
                if initialCheckFinished && !engineReady && (!setup || guided) {
                    if bottles.isEmpty { welcome() } else { showSetup() }
                }
            }
        }
    }

    private var librarySheets: some View {
        libraryContent
        .sheet(isPresented: Binding(get: { incomingFile != nil && engineReady && !setup }, set: {
            if !$0 { incomingFile = nil }
        })) {
            if let file = incomingFile {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Open \(file.lastPathComponent)").font(.title2.bold()).lineLimit(2)
                    Text("Choose where to run this file.").foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(bottles, id: \.self) { space in
                                Button {
                                    incomingFile = nil
                                    selected = space
                                    launch(space, file)
                                } label: { Label(Launcher.spaceTitle(space), systemImage: "shippingbox") }.actionStyle()
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: min(205, CGFloat(bottles.count * 36)))
                    HStack {
                        Button("Cancel") { incomingFile = nil }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("New Space") {
                            incomingFile = nil
                            fileAfterCreate = file
                            name = ""
                            creating = true
                        }.actionStyle(primary: true)
                    }
                }.padding(24).frame(width: 380)
            }
        }
        .sheet(item: $review) { request in
            DependencySheet(request: request) { installers in
                review = nil
                runApp(request, with: installers)
            }
        }
        .sheet(item: $graphicsTarget) { target in
            GraphicsPicker(space: target.space, suggested: target.suggested) { revision += 1 }
        }
        .alert("DirectX 12", isPresented: Binding(get: { graphicsWarning != nil },
            set: { if !$0 { graphicsWarning = nil } }), presenting: graphicsWarning) { warning in
            if DirectX12.supported {
                if path(for: warning.space) == Engine.sikarugir.path {
                    Button("Graphics") { graphicsTarget = GraphicsTarget(space: warning.space, suggested: .d3dMetal) }
                } else {
                    Button("Engine") { showSetup(space: warning.space) }.disabled(running > 0)
                }
            }
            Button("Play anyway", action: warning.play)
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text(DirectX12.advice) }
        .alert("Uninstall game?", isPresented: Binding(get: { gameRemoval != nil },
            set: { if !$0 { gameRemoval = nil } }), presenting: gameRemoval) { game in
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { uninstall(game.id, title: game.title) }
        } message: { game in
            Text(localized("The folder for %@ and any saves inside it will move to the Trash. You can reinstall the game from Epic Library.", game.title))
        }
        .alert("Move space to Trash?", isPresented: Binding(get: { removal != nil },
            set: { if !$0 { removal = nil } }), presenting: removal) { space in
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { trashSpace(space) }
        } message: { space in
            let title = Launcher.spaceTitle(space)
            Text("“\(title)” and its installed apps, settings and saved files will move to the Trash. You can restore them with Put Back in Finder.")
        }
        .sheet(isPresented: $setup, onDismiss: {
            welcomeSeen = true
            guided = false
            engineSpace = nil
            setupGame = nil
        }) {
            Group {
                if guided {
                    Welcome(spaces: bottles, installed: readyLibraries, initial: firstLauncher,
                            initialFile: firstFile, browse: { setup = false },
                            manual: { incomingFile = firstFile; showSetup() },
                            viewSpace: viewSpace, start: beginGuided)
                        .id(firstFile)
                        .disabled(activity != nil)
                        .opacity(activity == nil ? 1 : 0)
                        .overlay { if let activity { guidedProgress(activity) } }
                        .alert("Setup paused", isPresented: Binding(get: { !setupMessage.isEmpty },
                            set: { if !$0 { setupMessage = "" } })) {
                            Button("OK") { setupMessage = "" }
                        } message: { Text(setupMessage) }
                } else { onboarding }
            }.interactiveDismissDisabled(activity != nil)
        }
        .sheet(item: $issue) { problem in
            RecoverySheet(issue: problem, hasSpace: bottles.contains(problem.launcher.rawValue),
                          retry: { issue = nil; install(problem.launcher) },
                          viewSpace: { issue = nil; selected = problem.launcher.rawValue })
        }
        .alert("Steam is installed", isPresented: Binding(get: { installedSteam != nil },
            set: { if !$0 { installedSteam = nil } }), presenting: installedSteam) { file in
            Button("Open Steam") { launch(Launcher.steam.rawValue, file) }
            Button("Later", role: .cancel) {}
        } message: { _ in
            Text("Steam will download its first update when you open it. Keep the update window open until sign-in appears.")
        }
        .alert("Install launcher", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button("Install") { install(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            let action = bottles.contains(item.rawValue) ? localized("Use the existing") : localized("Create a new")
            let instructions = localized("After any Microsoft setup prompts, Steam installs automatically in its default folder.")
            Text(localized("%@ space for %@. %@%@%@", action, item.title, instructions, "", ""))
        }
        .onChange(of: selected) { _ in
            query = ""
            showAllFiles = false
            showEpicGames = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if selected != catalogID && selected != compatibilityID && !scanning { revision += 1 }
        }
        .task(id: "\(revision):\(selected ?? catalogID)") {
            apps = []
            executables = []
            scanning = false
            guard let selected, selected != catalogID, selected != compatibilityID else { return }
            scanning = true
            do {
                let result = try await execute(["apps", selected], wine: wine)
                let drive = try SpaceStorage.checkedSpace(selected).appending(path: "drive_c")
                let items = await Task.detached { AppLibrary.installed(result, drive: drive) }.value
                guard !Task.isCancelled else { return }
                apps = items
                executables = result.split(separator: "\n").map { .plain(URL(filePath: String($0))) }
            } catch {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
            }
            scanning = false
        }
        .alert("New Space", isPresented: $creating) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                let file = fileAfterCreate
                fileAfterCreate = nil
                perform(localized("Creating %@…", name), ["create", name], thenOpen: file)
            }
                .disabled(name.isEmpty)
        } message: {
            Text("A space keeps apps and settings together. Give it a name like Studio or Games.")
        }
    }

    var body: some View {
        librarySheets
        .alert(EpicLibrary.genshinTitle, isPresented: Binding(get: { genshinFailure != nil },
            set: { if !$0 { genshinFailure = nil } }), presenting: genshinFailure) { failure in
            if failure.recovery == .verifyFiles, let library = genshinLibrary, library.spaceName == failure.space {
                Button("Verify game files") {
                    viewSpace(failure.space)
                    genshinSession.verify(library)
                }.disabled(genshinSession.task != nil)
            }
            Button("Close", role: .cancel) {}
        } message: { Text(verbatim: $0.message) }
        .alert("Vintide", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        } message: { Text(notice ?? "") }
    }

    private var engineName: String {
        Engine.allCases.first(where: { $0.path == wine })?.rawValue ?? (wine.isEmpty ? localized("App settings") : localized("Custom Wine"))
    }

    private func path(for space: String) -> String {
        let choice = SpaceEngine.choice(space)
        return choice == .alloy ? Alloy.selected(space).path : (choice?.path ?? wine)
    }

    private func welcome(_ launcher: Launcher? = nil) {
        guard activity == nil else { return }
        setupMessage = ""
        firstLauncher = launcher
        firstFile = incomingFile
        incomingFile = nil
        guided = true
        setup = true
    }

    private func showSetup(space: String? = nil) {
        guided = false
        engineSpace = space
        setupMessage = ""
        let options = Engine.options(for: space)
        let current = space.map(path(for:)) ?? wine
        engine = options.first(where: { $0.path == current }) ?? options.first ?? .stable
        if let space, options.contains(.alloy), SpaceEngine.choice(space) == .alloy { engine = .alloy }
        if current == Engine.stable.path && options.contains(.wineDXVK) { engine = .wineDXVK }
        setup = true
    }

    private var onboarding: some View {
        VStack(spacing: 16) {
            if let logo = Bundle.main.image(forResource: "logo.svg") {
                Image(nsImage: logo).resizable().frame(width: 76, height: 76)
            }
            Text(engineSpace.map { localized("Engine for %@", Launcher.spaceTitle($0)) } ?? localized("Default engine")).font(.largeTitle.bold())
            if Engine.available.isEmpty {
                Text("This Mac needs an Apple silicon engine. Both download options require Rosetta, which is no longer generally available. You can still browse your library or choose a compatible local Wine build.")
            } else {
                Text(engineSpace == nil
                     ? localized("Applies to spaces that use the default. Spaces with their own engine keep it.")
                     : localized("Quit this space’s apps first. Changing engines can update its Windows settings. Other spaces keep their settings."))
                if Engine.available.count > 1 {
                    Picker("Engine", selection: $engine) {
                        ForEach(Engine.options(for: engineSpace)) { option in Text(option.rawValue).tag(option) }
                    }.pickerStyle(.segmented).labelsHidden().disabled(activity != nil)
                }
                VStack(spacing: 5) {
                    if engine == .alloy {
                        Text("Experimental · DirectX 11 & 12").font(.headline)
                    } else if engine != .wineDXVK {
                        Text(engine == .sikarugir ? localized("Wine 10 for games") : localized("Wine 11 for everyday apps")).font(.headline)
                    }
                    Text(engine.installed ? localized("Already on this Mac") : localized("%@ · %@ download", engine.rawValue, engine.size))
                    #if arch(arm64)
                    Text("Requires Rosetta on Apple silicon.").font(.caption)
                    #endif
                }.foregroundStyle(.secondary)
            }
            if !setupMessage.isEmpty { Text(setupMessage).foregroundStyle(.red).textSelection(.enabled) }
            if let activity {
                if let download {
                    TransferProgress(title: activity, task: download)
                } else {
                    ProgressView(activity).progressViewStyle(.linear)
                }
                Button("Cancel") { setupTask?.cancel() }.actionStyle()
            } else {
                if !Engine.available.isEmpty {
                    Button(engine.installed ? localized("Use %@", engine.rawValue) : localized("Install %@", engine.rawValue)) {
                        configureWine(nil)
                    }.actionStyle(primary: true).controlSize(.large).keyboardShortcut(.defaultAction)
                }
                HStack {
                    if let space = engineSpace {
                        if engineReady && SpaceEngine.choice(space) != nil {
                            Button("Use default") { configureWine(wine) }.actionStyle()
                        }
                    } else { Button("Choose local Wine…") { chooseWine() }.actionStyle() }
                    Button(bottles.isEmpty ? localized("Browse first") : localized("Cancel")) { setup = false }.actionStyle()
                }
            }
        }.multilineTextAlignment(.center).padding(34).frame(width: 480)
        .background(LinearGradient(colors: [.teal.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom))
    }

    private func configureWine(_ candidate: String?) {
        setup = true
        setupMessage = ""
        activity = candidate == nil && !engine.installed
            ? localized("Downloading and checking %@…", engine.rawValue) : localized("Checking Wine…")
        setupTask = Task {
            defer { activity = nil; setupTask = nil; download = nil }
            do {
                let path: String
                if let candidate { path = candidate }
                else {
                    path = try await engine.install { label, task in
                        DispatchQueue.main.async {
                            guard setupTask != nil else { return }
                            activity = label
                            download = task
                        }
                    }
                }
                _ = try await execute(["doctor"], wine: path)
                try Task.checkCancellation()
                if let space = engineSpace {
                    try await SpaceEngine.requireIdle(space)
                    try SpaceEngine.save(candidate == nil ? engine : nil, for: space)
                    revision += 1
                } else {
                    if path != wine {
                        for space in bottles where SpaceEngine.choice(space) == nil {
                            try await SpaceEngine.requireIdle(space)
                        }
                    }
                    wine = path
                }
                if !engineReady && wine.isEmpty && engine != .alloy { wine = engine == .wineDXVK ? Engine.stable.path : path }
                engineReady = true
                setup = false
            } catch { setupMessage = Task.isCancelled ? "" : error.localizedDescription }
        }
    }

    private var catalog: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Discover").font(.largeTitle.bold())
                    Spacer()
                    Button("Guided setup…") { welcome() }.actionStyle().disabled(running > 0)
                }
                Text("Game libraries").font(.title3.bold())
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                let results = Launcher.allCases.filter {
                    search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) ||
                        ($0 == .epic && localized("Epic Library").localizedCaseInsensitiveContains(search))
                }
                let macApps = MacLauncher.allCases.filter { search.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(search) }
                let showGenshin = search.isEmpty || "Genshin Impact HoYoverse HoYoPlay".localizedCaseInsensitiveContains(search)
                if !showGenshin && results.isEmpty && macApps.isEmpty { Text("No matching apps.").foregroundStyle(.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 16)], spacing: 16) {
                    ForEach(results) { item in
                        LauncherTile(item: item, existing: bottles.contains(item.rawValue), installed: readyLibraries.contains(item),
                                     install: { requestInstall(item) }, view: {
                                         viewSpace(item.rawValue)
                                         if item == .steam, let app = steamExecutable { launch(item.rawValue, app) }
                                     })
                    }
                    if showGenshin {
                        GenshinCard {
                            Button(genshinLibrary != nil || epicLibrary?.hasDirectDownload == true
                                   ? localized("Open") : localized("Create space")) {
                                openGenshin()
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                MacLaunchers(options: macApps)
                Divider()
                Text("Bring your own app").font(.headline)
                Text("Open a Windows app, installer or shortcut (.exe, .msi or .lnk). Each space keeps its own apps and settings.").foregroundStyle(.secondary)
                HStack {
                    newBottle.actionStyle(primary: true)
                    if !bottles.isEmpty {
                        Menu("Open file in…") {
                            ForEach(bottles, id: \.self) { bottle in
                                Button(Launcher.spaceTitle(bottle)) { selected = bottle; chooseFile(bottle) }
                            }
                        }.fixedSize()
                    }
                }
            }.padding(28)
        }.disabled(activity != nil)
    }

    @MainActor private func runSetup(_ args: [String], wine: String, serviceLog: WineServiceLog? = nil) async throws -> String {
        guard args.first == "run", args.count >= 3,
              let setup = InstallerWindow(file: URL(filePath: args[2])) else {
            return try await execute(args, wine: wine, serviceLog: serviceLog)
        }
        let opening = activity
        let existing = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        let monitor = Task { @MainActor in
            while !Task.isCancelled {
                let window = setup.find(excluding: existing)
                if window != installerWindow {
                    installerWindow = window
                    activity = window == nil ? opening : localized("Follow the %@ setup window.", setup.title)
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        defer {
            monitor.cancel()
            installerWindow = nil
        }
        return try await execute(args, wine: wine, serviceLog: serviceLog)
    }

    private var readyLibraries: Set<Launcher> {
        var ready: Set<Launcher> = steamExecutable == nil ? [] : [.steam]
        if bottles.contains(EpicLibrary.space) && !epicNeedsSetup { ready.insert(.epic) }
        return ready
    }

    private func viewSpace(_ space: String) {
        selected = space
        showEpicGames = true
        showAllFiles = false
        setup = false
    }

    private func openGenshin() {
        if let genshinLibrary { viewSpace(genshinLibrary.spaceName); return }
        if epicLibrary?.hasDirectDownload == true { viewSpace(EpicLibrary.space); return }
        guard engineReady else { showSetup(); return }
        guard activity == nil else { return }
        var space = EpicLibrary.genshinTitle
        var index = 1
        while bottles.contains(where: { $0.caseInsensitiveCompare(space) == .orderedSame }) {
            index += 1
            space = "\(EpicLibrary.genshinTitle) \(index)"
        }
        activity = localized("Creating %@…", space)
        Task {
            defer { activity = nil }
            do {
                let chosen = Engine.sikarugir.installed && Engine.available.contains(.sikarugir) ? Engine.sikarugir.path : wine
                _ = try await execute(["create", space], wine: chosen, creatingGenshin: true)
                let root = try SpaceStorage.checkedSpace(space)
                try Data().write(to: root.appending(component: ".vintide-genshin"), options: .atomic)
                if let engine = Engine.allCases.first(where: { $0.path == chosen }) {
                    try SpaceEngine.save(engine, for: space)
                    if engine == .sikarugir && GraphicsLayer.dxmt.available && GraphicsStore.ready(.dxmt) {
                        try await GraphicsStore.set(.dxmt, for: space)
                    }
                }
                await reload(prefer: space)
            } catch {
                await reload()
                notice = error.localizedDescription
            }
        }
    }

    private func requestInstall(_ item: Launcher) {
        if item == .epic {
            if readyLibraries.contains(item) { viewSpace(item.rawValue) }
            else { welcome(item) }
        } else { pending = item }
    }

    private func install(_ item: Launcher) {
        if item == .epic { requestInstall(item); return }
        guard engineReady else { welcome(item); return }
        activity = localized("Checking Wine…")
        Task {
            defer { activity = nil }
            let chosen = path(for: item.rawValue)
            do { _ = try await execute(["doctor"], wine: chosen) }
            catch {
                activity = nil
                showSetup(space: bottles.contains(item.rawValue) ? item.rawValue : nil)
                return
            }
            await installLauncher(item, wine: chosen)
        }
    }

    @MainActor private func installLauncher(_ item: Launcher, wine: String, plan: SetupPlan? = nil) async {
        installingLauncher = true
        defer { installingLauncher = false }
        do {
            let graphics: GraphicsLayer = wine == Engine.sikarugir.path ? (plan?.graphics ?? .standard) : .standard
            let prepare: (() async throws -> Void)? = graphics == .standard ? nil
                : { try await GraphicsStore.set(graphics, for: item.rawValue) }
            try await item.install(run: { args in
                let result = try await runSetup(args, wine: wine)
                if args.first == "create", let plan {
                    if item == .epic { try Data().write(to: EpicLibrary().pendingSetup, options: .atomic) }
                    try SpaceEngine.save(plan.engine, for: item.rawValue)
                }
                return result
            }, prepareMetal: prepare, progress: { message in await MainActor.run { activity = message } })
            if item == .epic {
                let library = try EpicLibrary()
                if library.needsSetup { try FileManager.default.removeItem(at: library.pendingSetup) }
            }
            await reload(prefer: item.rawValue)
            if item == .epic { viewSpace(item.rawValue) }
            else { setup = false; installedSteam = steamExecutable }
        } catch {
            await reload()
            setup = false
            issue = error as? InstallationIssue ?? InstallationIssue(item, localized("Couldn’t check %@", item.title),
                localized("Check the space in your library before trying again."), error: error)
        }
    }

    private func guidedProgress(_ title: String) -> some View {
        VStack(spacing: 18) {
            if let setupGame {
                GameCover(game: setupGame).frame(width: 240)
                Text(setupGame.name).font(.title2.bold()).lineLimit(2)
            } else {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 68, height: 68)
            }
            if let download { TransferProgress(title: title, task: download) }
            else { ProgressView(title).progressViewStyle(.linear) }
            if let installerWindow, !installerWindow.isTerminated {
                Button("Show installer") {
                    installerWindow.unhide()
                    installerWindow.activate(options: [.activateAllWindows])
                }.actionStyle(primary: true)
            } else if !installingLauncher {
                Button("Cancel") { setupTask?.cancel(); download?.cancel() }.actionStyle()
            } else {
                Text("Keep Vintide open and follow any installer prompts.").foregroundStyle(.secondary)
            }
        }.padding(32).frame(width: 480)
        .background(LinearGradient(colors: [.teal.opacity(0.15), .clear], startPoint: .top, endPoint: .bottom))
    }

    private func beginGuided(_ plan: SetupPlan, launcher: Launcher?, file: URL?, game: Compatibility.Game?) {
        guard activity == nil else { return }
        setupGame = game
        activity = localized("Preparing your Mac…")
        setupTask = Task { @MainActor in
            defer { activity = nil; setupTask = nil; download = nil }
            let existing = launcher.map { bottles.contains($0.rawValue) } ?? false
            do {
                let chosen: String
                if existing, let launcher {
                    chosen = path(for: launcher.rawValue)
                } else {
                    let report: Engine.Report = { label, task in
                        Task { @MainActor in
                            guard setupTask != nil && !installingLauncher else { return }
                            activity = label
                            download = task
                        }
                    }
                    chosen = try await plan.engine.install(report: report)
                    try Task.checkCancellation()
                    if plan.engine == .sikarugir && plan.graphics != .standard {
                        try await GraphicsStore.prepareDownload(plan.graphics, report: report)
                    }
                }
                download = nil
                activity = localized("Checking your setup…")
                _ = try await execute(["doctor"], wine: chosen)
                try Task.checkCancellation()
                if !engineReady && wine.isEmpty && !existing { wine = plan.engine == .wineDXVK ? Engine.stable.path : chosen }
                engineReady = true
                if let launcher {
                    await installLauncher(launcher, wine: chosen, plan: existing ? nil : plan)
                } else if let file {
                    var space = "Windows Apps"
                    var number = 1
                    while bottles.contains(where: { $0.caseInsensitiveCompare(space) == .orderedSame }) {
                        number += 1
                        space = "Windows Apps \(number)"
                    }
                    installingLauncher = true
                    defer { installingLauncher = false }
                    activity = localized("Creating %@…", space)
                    _ = try await execute(["create", space], wine: chosen)
                    try SpaceEngine.save(plan.engine, for: space)
                    await reload(prefer: space)
                    try Task.checkCancellation()
                    if plan.graphics != .standard { try await GraphicsStore.set(plan.graphics, for: space) }
                    setup = false
                    activity = nil
                    launch(space, file)
                }
            } catch {
                if !Task.isCancelled {
                    setupMessage = error.localizedDescription
                }
            }
        }
    }

    private func alloyVersions(_ space: String) -> some View {
        let versions = Alloy.installed
        let pinned = UserDefaults.standard.string(forKey: Alloy.pinKey(space))
        let pin = versions.first { $0.id == pinned }?.id
        return Menu {
            Picker("Alloy", selection: Binding(get: { pin ?? "" }, set: { id in
                Task {
                    do { try await alloyUpdates.select(Alloy.installed.first { $0.id == id }, space: space) }
                    catch { notice = error.localizedDescription }
                }
            })) {
                Text("Latest installed").tag("")
                ForEach(versions, id: \.id) { Text(verbatim: $0.title).tag($0.id) }
            }
        } label: {
            Label(Alloy.selected(id: pin, versions: versions).title, systemImage: pin == nil ? "arrow.triangle.2.circlepath" : "pin")
        }.fixedSize().disabled(working || alloyUpdates.checking)
    }

    private var newBottle: some View {
        Button { if engineReady { fileAfterCreate = nil; name = ""; creating = true } else { showSetup() } } label: {
            Label("New Space", systemImage: "plus.circle")
        }.disabled(activity != nil)
    }

    private func busySpace(_ space: String) -> Bool {
        (space == EpicLibrary.space && epicSession.task != nil) ||
        (space == genshinLibrary?.spaceName && genshinSession.task != nil)
    }

    private func deleteButton(_ space: String) -> some View {
        Button(role: .destructive) { removal = space } label: {
            Label("Delete Space…", systemImage: "trash")
        }.disabled(activity != nil || running > 0 || busySpace(space))
    }

    private func uninstall(_ id: String, title: String) {
        let session = removingStandalone ? genshinSession : epicSession
        guard let library = removingStandalone ? genshinLibrary : epicLibrary,
              activity == nil, session.task == nil else { return }
        activity = localized("Moving %@ to Trash…", title)
        Task {
            defer {
                session.readInstalled(library)
                revision += 1
                activity = nil
            }
            do { try await library.uninstall(id) }
            catch { notice = localized("Couldn’t move %@ to the Trash. Close its apps and try again.", title) }
        }
    }

    private func trashSpace(_ space: String) {
        guard running == 0, activity == nil, bottles.contains(space),
              !busySpace(space) else { return }
        activity = localized("Moving %@ to Trash…", space)
        Task {
            defer { activity = nil }
            do {
                try SpaceStorage.trash(space)
                await reload()
            } catch { notice = localized("Couldn’t move %@ to the Trash. Close its apps and try again.", space) }
        }
    }

    private func applications(_ bottle: String) -> some View {
        let visible = showAllFiles ? executables : apps
        let matches = visible.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(Launcher.spaceTitle(bottle)).font(.largeTitle.bold()).lineLimit(1)
                Spacer()
                Menu {
                    Toggle("Show all executable files", isOn: $showAllFiles)
                    Divider()
                    deleteButton(bottle)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().help("Space options").accessibilityLabel("Space options")
                Button("Settings") {
                    if engineReady { perform(localized("Opening settings…"), ["config", bottle]) }
                    else { showSetup() }
                }.actionStyle()
                Button("Open File…") { chooseFile(bottle) }.actionStyle(primary: true)
            }.controlSize(.large)
            HStack {
                Button { showSetup(space: bottle) } label: {
                    HStack {
                        Image(systemName: "gearshape")
                        Text(SpaceEngine.choice(bottle).map { localized("Engine: %@", $0.rawValue) } ?? localized("Default · %@", engineName)).fontWeight(.semibold)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }.actionStyle().disabled(activity != nil || running > 0)
                if SpaceEngine.choice(bottle) == .alloy {
                    alloyVersions(bottle)
                } else if path(for: bottle) == Engine.sikarugir.path {
                    Button { graphicsTarget = GraphicsTarget(space: bottle) } label: {
                        HStack {
                            Label("Graphics", systemImage: "display")
                            Text(GraphicsStore.selected(bottle).rawValue).fontWeight(.semibold)
                            Image(systemName: "chevron.down").font(.caption)
                        }
                    }.actionStyle().help("Choose graphics for this space")
                }
            }
            if Alloy.permitted(bottle) { LiveRendererView(space: bottle).id(bottle) }
            if bottle == EpicLibrary.space, !showAllFiles {
                HStack {
                    Picker("Epic Library", selection: $showEpicGames) {
                        Text("Epic Library").tag(true)
                        Text("Apps & Games").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    if epicNeedsSetup {
                        Button("Continue setup") { welcome(.epic) }.actionStyle(primary: true)
                    }
                }
            }
            if !showAllFiles, let library = bottle == genshinLibrary?.spaceName ? genshinLibrary :
                (bottle == EpicLibrary.space && showEpicGames ? epicLibrary : nil) {
                EpicLibraryView(library: library, wine: path(for: bottle), session: library.standalone ? genshinSession : epicSession, play: { app in
                    guard engineReady else { showSetup(space: bottle); return }
                    let request = LaunchRequest(space: bottle, app: app.file, installers: [])
                    runApp(request, with: [], game: app)
                }, playARM: { app in
                    guard library.standalone, GenshinARM.supported, app.epicID == EpicLibrary.genshinID,
                          running == 0, activity == nil else { return }
                    let request = LaunchRequest(space: bottle, app: app.file, installers: [])
                    startApp(request, with: [], game: app, arm: true)
                }, check: { title in
                    compatibilitySearch = title
                    selected = compatibilityID
                }, remove: { removingStandalone = library.standalone; gameRemoval = ($0, $1) })
                .disabled(library.standalone && running > 0).id(library.id)
            } else {
                installedApps(bottle, visible: visible, matches: matches)
            }
        }.padding(24).disabled(activity != nil)
        .onChange(of: genshinSession.downloading) { game in
            if game == nil && bottle == genshinLibrary?.spaceName { revision += 1 }
        }
        .onChange(of: epicSession.downloading) { game in
            if game == nil && bottle == EpicLibrary.space { revision += 1 }
        }
    }

    @ViewBuilder private func installedApps(_ bottle: String, visible: [LibraryApp], matches: [LibraryApp]) -> some View {
        if let item = Launcher(rawValue: bottle), item == .steam, steamExecutable == nil && !scanning {
            HStack {
                Text("Your space is ready. Finish installing \(bottle) or open a file above.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Continue setup") { install(item) }.actionStyle(primary: true)
            }.padding(14).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
        }
        HStack(spacing: 10) {
            Text(showAllFiles ? localized("All files") : localized("Apps & Games")).font(.title3.bold())
            Text("\(matches.count)").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: 195).floatingBar()
            Button { Task { await reload() } } label: {
                Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }.actionStyle().keyboardShortcut("r").help("Refresh apps")
        }.padding(.top, 10)
        Divider()
        if scanning {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if matches.isEmpty {
            Text(visible.isEmpty
                 ? (bottle == EpicLibrary.space ? localized("Use Epic Library in Vintide to install games.") : localized("Use Open File to open a Windows installer or application."))
                 : localized("No matching apps."))
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138, maximum: 178), spacing: 12)], spacing: 8) {
                    ForEach(matches) { app in
                        AppTile(app: app, checkCompatibility: {
                            compatibilitySearch = app.title
                            selected = compatibilityID
                        }, remove: app.epicID.map { id in
                            { removingStandalone = false; gameRemoval = (id, app.title) }
                        }) {
                            if app.launcher != nil {
                                guard engineReady else { showSetup(); return }
                                runApp(LaunchRequest(space: bottle, app: app.file, installers: []),
                                       with: [], game: app)
                            } else { launch(bottle, app.file) }
                        }
                    }
                }
            }
        }
    }

    private func chooseWine() {
        let panel = NSOpenPanel()
        panel.prompt = localized("Select Wine")
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            configureWine(url.path)
        }
    }

    private func chooseFile(_ bottle: String) {
        guard engineReady else { showSetup(); return }
        let panel = NSOpenPanel()
        panel.prompt = localized("Run")
        panel.allowedContentTypes = ["exe", "msi", "lnk"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { launch(bottle, url) }
    }

    private func launch(_ bottle: String, _ file: URL) {
        guard engineReady else { showSetup(); return }
        guard activity == nil else { return }
        activity = localized("Checking for nearby installers…")
        Task {
            let installers: [NearbyInstaller]
            do { installers = try await Task.detached { try NearbyInstaller.scan(beside: file) }.value }
            catch {
                activity = nil
                notice = localized("Couldn’t check for extra installers. Make sure the folder is accessible, then try again.")
                return
            }
            activity = nil
            let request = LaunchRequest(space: bottle, app: file, installers: installers)
            if request.installers.isEmpty { runApp(request, with: []) }
            else { review = request }
        }
    }

    private func runApp(_ request: LaunchRequest, with installers: [NearbyInstaller], game: LibraryApp? = nil) {
        let title = game?.title ?? request.app.deletingPathExtension().lastPathComponent
        let steamID = game?.launcher == .steam ? game?.arguments.last.flatMap { UInt32($0) } : nil
        if DirectX12.requires(title, steamID: steamID), SpaceEngine.choice(request.space) != .alloy,
           path(for: request.space) != Engine.sikarugir.path || GraphicsStore.selected(request.space) != .d3dMetal {
            graphicsWarning = (request.space, { startApp(request, with: installers, game: game) })
            return
        }
        startApp(request, with: installers, game: game)
    }

    private func startApp(_ request: LaunchRequest, with installers: [NearbyInstaller], game: LibraryApp?, arm: Bool = false) {
        let bottle = request.space
        let wine = arm ? GenshinARM.binary.path : path(for: bottle)
        running += 1
        Task {
            defer { running -= 1 }
            for installer in installers {
                activity = localized("Installing %@…", installer.title)
                do {
                    _ = try await execute(["run", bottle, installer.file.path], wine: wine)
                    activity = nil
                } catch {
                    activity = nil
                    notice = localized("%@ setup didn’t finish. Your app hasn’t opened. Try again or choose Open without installing.", installer.title)
                    return
                }
            }
            await MicrophoneAccess.requestIfNeeded()
            do {
                if let game, game.epicID != nil {
                    let standalone = bottle == genshinLibrary?.spaceName
                    let library = try EpicLibrary(standaloneSpace: standalone ? bottle : nil)
                    if game.epicID == EpicLibrary.genshinID && game.file.lastPathComponent == "GenshinImpact.exe" {
                        let services = try? WineServiceLog()
                        do {
                            activity = localized("Checking %@…", EpicLibrary.genshinTitle)
                            defer { activity = nil }
                            try await library.checkGenshin(game.file)
                            if arm {
                                let home = try GenshinARM.home(for: bottle)
                                try await GenshinARM.install { message in await MainActor.run { activity = message } }
                                activity = localized("Starting %@…", GenshinARM.title)
                                if !FileManager.default.fileExists(atPath: home.appending(component: bottle).path) {
                                    _ = try await execute(["create", bottle], wine: wine, serviceLog: services)
                                }
                                _ = try SpaceStorage.checkedSpace(bottle, under: home)
                            }
                            GenshinNetwork.prepareDispatch()
                            try await Launcher.prepareGenshin(in: bottle, standalone: standalone, run: { args in
                                if arm {
                                    let command = args.first == "run" ? args + ["/quiet"] : args
                                    return try await execute(command, wine: wine, serviceLog: services)
                                }
                                return try await runSetup(args, wine: wine, serviceLog: services)
                            }, progress: { message in await MainActor.run { activity = message } })
                        }
                        let start = services?.markLaunch() ?? 0
                        let log = GenshinDriverLog(executable: game.file)
                        do {
                            _ = try await execute(["run", bottle, game.file.path], wine: wine, serviceLog: services)
                        } catch let error as CommandError {
                            let serviceOutput = services?.messages(since: start) ?? ""
                            let failure = CommandError(details: error.details + "\n" + serviceOutput,
                                                       driverFailure: log.failure())
                            if let recovery = failure.genshinRecovery, standalone || recovery == .incompatibleDriver {
                                var message = genshinMessage(failure, wine: wine, bottle: bottle)
                                if recovery == .incompatibleDriver {
                                    message += "\n\n" + localized("Wine couldn’t load the Windows driver required by Genshin Impact. Reinstalling the game won’t add this Windows component.")
                                }
                                if await GenshinNetwork.checkHosts() {
                                    message += "\n\n" + localized("Some HoYoverse addresses point to this Mac. Check your network filters or /etc/hosts before trying again.")
                                }
                                genshinFailure = (bottle, message, recovery)
                                return
                            }
                            throw failure
                        }
                    } else {
                        try? await MouseRecovery.prepare(library.prefix) { command in
                            try await execute(["exec", bottle] + command, wine: wine)
                        }
                        try await library.launch(game, wine: wine)
                    }
                    return
                }
                _ = try await execute(game?.command(in: bottle) ?? ["run", bottle, request.app.path], wine: wine)
                if Launcher(rawValue: bottle) != nil { await reload() }
                else if selected == bottle { revision += 1 }
            } catch {
                if request.app.lastPathComponent.lowercased() == "genshinimpact.exe",
                   let failure = error as? CommandError {
                    notice = genshinMessage(failure, wine: wine, bottle: bottle)
                } else if game?.epicID != nil { notice = error.localizedDescription }
                else if let game, let service = game.service {
                    notice = localized("Couldn’t start %@ through %@. Open %@ in this space, sign in and try launching the game from its library.", game.title, service, service)
                } else { notice = error.localizedDescription }
            }
        }
    }

    private func genshinMessage(_ failure: CommandError, wine: String, bottle: String) -> String {
        let engine = wine == GenshinARM.binary.path ? GenshinARM.title :
            (Engine.allCases.first { $0.path == wine }?.rawValue ?? "Wine")
        let graphics = wine == Engine.sikarugir.path ? " · " + GraphicsStore.selected(bottle).rawValue : ""
        return localized("Genshin Impact stopped unexpectedly. Exit code %@.", failure.launchCode)
            + "\nVintide " + AppRelease.current + " · " + engine + graphics
            + "\nmacOS " + ProcessInfo.processInfo.operatingSystemVersionString
    }

    private func reload(prefer: String? = nil) async {
        do {
            bottles = try await execute(["list"], wine: wine).split(separator: "\n").map(String.init)
            steamExecutable = nil
            if bottles.contains(Launcher.steam.rawValue),
               let paths = try? await execute(["apps", Launcher.steam.rawValue], wine: wine) {
                steamExecutable = Launcher.steam.location(in: paths)
            }
            epicLibrary = bottles.contains(EpicLibrary.space) ? try EpicLibrary() : nil
            genshinLibrary = bottles.lazy.compactMap { name -> EpicLibrary? in
                guard name.hasPrefix(EpicLibrary.genshinTitle),
                      let space = try? SpaceStorage.checkedSpace(name),
                      FileManager.default.fileExists(atPath: space.appending(component: ".vintide-genshin").path)
                else { return nil }
                return try? EpicLibrary(standaloneSpace: name)
            }.first
            selected = prefer ?? selected.flatMap { ($0 == catalogID || $0 == compatibilityID || bottles.contains($0)) ? $0 : nil } ?? catalogID
            revision += 1
        } catch { notice = error.localizedDescription }
    }

    private func perform(_ title: String, _ args: [String], thenOpen file: URL? = nil) {
        guard activity == nil else { return }
        activity = title
        Task {
            defer { if activity == title { activity = nil } }
            do {
                let chosen = args.first == "config" ? path(for: args[1]) : wine
                _ = try await execute(args, wine: chosen)
                if args.first == "doctor" { notice = localized("Your engine is ready.") }
                else {
                    await reload(prefer: args.first == "create" ? args.last : nil)
                    if let file, let space = args.last {
                        activity = nil
                        launch(space, file)
                    }
                }
            } catch { notice = error.localizedDescription }
        }
    }
}
