import SwiftUI
import WebKit

// Owned by the window so switching spaces never drops an in-flight download.
@MainActor final class EpicSession: ObservableObject {
    @Published var games: [EpicLibrary.Game] = []
    @Published var installed: [String: LibraryApp] = [:]
    @Published var connected = false
    @Published var loaded = false
    @Published var task: Task<Void, Never>?
    @Published var status = ""
    @Published var progress = EpicLibrary.Transfer()
    @Published private(set) var filesToRepair: Int?
    @Published var failure: String?
    @Published var downloading: String?
    @Published private(set) var stopping = false
    private var profile: URL?

    func open(_ library: EpicLibrary) {
        if profile != library.profile {
            filesToRepair = nil
            profile = library.profile
            games = []
            installed = [:]
            loaded = false
            failure = nil
        }
        guard task == nil else { return }
        if library.standalone {
            games = [.init(app_name: EpicLibrary.genshinID, app_title: EpicLibrary.genshinTitle, metadata: nil)]
            readInstalled(library)
            return
        }
        connected = library.connected
        if connected && !loaded { load(library) }
    }

    func work(_ library: EpicLibrary, _ message: String, action: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        failure = nil
        filesToRepair = nil
        progress = EpicLibrary.Transfer()
        status = message
        task = Task {
            defer {
                connected = library.connected
                if !connected && !library.standalone { games = []; installed = [:]; loaded = false }
                downloading = nil
                stopping = false
                progress = EpicLibrary.Transfer()
                status = ""
                task = nil
            }
            do { try await action() }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    func load(_ library: EpicLibrary, code: String? = nil) {
        work(library, code == nil ? localized("Loading your games…") : localized("Connecting to Epic…")) {
            if let code { try await library.signIn(code) }
            self.status = localized("Loading your games…")
            self.games = try await library.list()
            self.readInstalled(library)
            self.loaded = true
        }
    }

    func readInstalled(_ library: EpicLibrary) {
        installed = Dictionary(uniqueKeysWithValues: library.installed().compactMap { app in
            app.epicID.map { ($0, app) }
        })
    }

    private func report(_ transfer: EpicLibrary.Transfer, for id: String) {
        if !stopping && downloading == id { progress = transfer }
    }

    func cancelDownload(_ id: String) {
        guard downloading == id, let task, !stopping else { return }
        stopping = true
        status = localized("Canceling download…")
        progress = EpicLibrary.Transfer()
        task.cancel()
    }

    func verify(_ library: EpicLibrary) {
        work(library, localized("Checking %@…", EpicLibrary.genshinTitle)) {
            let count = try await library.verifyGenshin { [weak self] value in
                await self?.showVerification(value)
            }
            try Task.checkCancellation()
            self.filesToRepair = count
        }
    }

    private func showVerification(_ value: EpicLibrary.Transfer) {
        progress = value
    }

    func install(_ game: EpicLibrary.Game, in library: EpicLibrary) {
        guard task == nil else { return }
        downloading = game.id
        work(library, localized("Downloading %@", game.title)) {
            defer { self.readInstalled(library) }
            try await library.install(game) { [weak self] value in
                await self?.report(value, for: game.id)
            }
        }
    }
}

struct EpicLibraryView: View {
    @Environment(\.locale) private var locale
    let library: EpicLibrary
    let wine: String
    @ObservedObject var session: EpicSession
    private var genshinWine: String {
        if wine == Engine.sikarugir.path && GraphicsStore.selected(library.spaceName) == .dxmt {
            return GraphicsStore.executable.path
        }
        return wine
    }
    @State private var confirmARM = false
    let play: (LibraryApp) -> Void
    let playARM: (LibraryApp) -> Void
    let check: (String) -> Void
    let remove: (String, String) -> Void
    @State private var achievements: EpicLibrary.Game?
    @State private var cancelID: String?
    @State private var proposed: EpicLibrary.Game?
    @State private var query = ""
    @State private var signingIn = false
    @State private var code = ""
    @State private var manual = false

    static let login = URL(string: "https://www.epicgames.com/id/login?redirectUrl=https%3A%2F%2Fwww.epicgames.com%2Fid%2Fapi%2Fredirect%3FclientId%3D34a02cf8f4414e29b15921876da36f9a%26responseType%3Dcode")!

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !library.standalone && session.connected {
                HStack {
                    TextField("Search your games", text: $query).textFieldStyle(.roundedBorder)
                    Button { session.load(library) } label: {
                        Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }.actionStyle().help("Refresh")
                    Button("Sign out") {
                        session.work(library, localized("Signing out…")) { try await library.disconnect() }
                    }.actionStyle()
                }.disabled(session.task != nil)
            }
            if let failure = session.failure {
                Text(failure).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if session.stopping {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(session.status).font(.headline)
                }
            } else if session.task != nil {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(session.status).font(.headline).fixedSize()
                                Spacer()
                                transferDetails.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(session.status).font(.headline).lineLimit(1)
                                transferDetails
                            }
                        }
                        ProgressView(value: session.progress.percent, total: 100).progressViewStyle(.linear)
                    }
                    if let value = session.progress.percent {
                        Text(value / 100, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    Button("Cancel") {
                        if let id = session.downloading { cancelID = id }
                        else { session.task?.cancel() }
                    }.actionStyle()
                }
            }
            if library.standalone {
                let game = EpicLibrary.genshin
                let resume = library.canResume(game.id)
                let app = session.installed[game.id]
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        GenshinCard {
                            if let app, !resume {
                                if GenshinARM.supported {
                                    Button("Play · ARM64") {
                                        if GenshinARM.ready() { playARM(app) }
                                        else { confirmARM = true }
                                    }.buttonStyle(.borderedProminent)
                                        .alert(GenshinARM.title, isPresented: $confirmARM) {
                                            Button("Cancel", role: .cancel) {}
                                            Button("Download and play") { playARM(app) }
                                        } message: {
                                            Text("Download Wine ARM64 and DXMT (139 MB) from YAAGL? Vintide will reuse your game files and install Visual C++ separately.")
                                        }
                                    Menu {
                                        Button("Use space engine") { play(app) }
                                    } label: { Image(systemName: "ellipsis.circle") }
                                    .fixedSize().accessibilityLabel("Use space engine")
                                } else {
                                    Button("Play") { play(app) }.buttonStyle(.borderedProminent)
                                }
                                Button("Update") { proposed = game }.buttonStyle(.bordered)
                            } else {
                                Button(resume ? localized("Resume") : localized("Install")) { proposed = game }
                                    .buttonStyle(.borderedProminent)
                            }
                        }.disabled(session.task != nil)
                        if library.hasDirectDownload && !resume {
                            Button { session.verify(library) } label: {
                                Label("Verify game files", systemImage: "checkmark.shield")
                            }.buttonStyle(.bordered).disabled(session.task != nil)
                            if let count = session.filesToRepair {
                                if count == 0 {
                                    Label("All game files match the latest version.", systemImage: "checkmark.circle")
                                        .foregroundStyle(.green)
                                } else {
                                    Text(localized("Missing, changed or outdated files: %@", String(count)))
                                    Button("Repair and update") { proposed = game }.buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        Text("Play checks the game files and installs missing Visual C++ components.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Label("Sign in to HoYoverse in the game. Use the same account and server to keep your progress. No Epic sign-in is needed.", systemImage: "person.crop.circle")
                            .fixedSize(horizontal: false, vertical: true)
                        GenshinDownloadNotice(arm: GenshinARM.supported, missingLoader: GenshinCompatibility.missingLoader(wine: genshinWine))
                        HStack {
                            Button("Check compatibility…") { check(game.title) }.buttonStyle(.bordered)
                            if library.hasDirectDownload {
                                Button("Uninstall game…", role: .destructive) { remove(game.id, game.title) }
                                    .buttonStyle(.bordered).disabled(session.task != nil)
                            }
                        }
                    }.padding(.vertical, 6)
                }
            } else if session.connected {
                let matches = session.games.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty && session.loaded { Text("No matching Windows games.").foregroundStyle(.secondary) }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 218), spacing: 16)], spacing: 20) {
                        ForEach(matches) { game in
                            EpicGameCard(game: game, installed: session.installed[game.id],
                                         resume: library.canResume(game.id), busy: session.task != nil,
                                         install: { proposed = game },
                                         play: play, check: { check(game.title) },
                                         remove: { remove(game.id, game.title) },
                                         achievements: { achievements = game })
                        }
                    }.padding(.vertical, 4)
                }
            } else if session.task == nil {
                ScrollView {
                    VStack(spacing: 14) {
                        Image(systemName: "gamecontroller.fill").font(.system(size: 42)).foregroundStyle(.teal)
                        Text("Install your Epic games here").font(.title2.bold())
                        Text("Sign in with Epic to see your library. Vintide uses Legendary as a background helper and keeps a separate sign-in on this Mac.")
                            .foregroundStyle(.secondary)
                        Button("Sign in with Epic") {
                            session.work(library, localized("Preparing Epic Library…")) {
                                _ = try await EpicLibrary.prepare()
                                try Task.checkCancellation()
                                signingIn = true
                            }
                        }.actionStyle(primary: true).controlSize(.large)
                    }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(22)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { session.open(library) }
        .onChange(of: session.downloading) { _ in cancelID = nil }
        .alert("Cancel download?", isPresented: Binding(get: { cancelID != nil },
            set: { if !$0 { cancelID = nil } }), presenting: cancelID) { id in
            Button("Keep downloading", role: .cancel) {}
            Button("Cancel download", role: .destructive) { session.cancelDownload(id) }
        } message: { id in
            let title = session.games.first { $0.id == id }?.title ?? id
            Text(localized("Stop downloading %@? Downloaded files will be kept so you can resume later.", title))
        }
        .sheet(item: $achievements) { game in
            EpicAchievementsView(library: library, game: game)
        }
        .sheet(item: $proposed) { game in
            EpicInstallReview(library: library, game: game, wine: genshinWine, resume: library.canResume(game.id),
                              update: game.id == EpicLibrary.genshinID ? library.hasDirectDownload : session.installed[game.id] != nil) {
                proposed = nil
                session.install(game, in: library)
            }
        }
        .sheet(isPresented: $signingIn, onDismiss: { manual = false; code = "" }) {
            VStack(alignment: .leading, spacing: 12) {
                if manual {
                    Text("Sign in on Epic’s website and paste the authorizationCode here. Keep it private.")
                    Link("Open Epic sign-in ↗", destination: Self.login)
                    SecureField(localized("Epic authorization code"), text: $code).textFieldStyle(.roundedBorder)
                    Button("Connect") { connect(code) }.actionStyle(primary: true).disabled(EpicLibrary.code(code) == nil)
                    Spacer()
                } else {
                    EpicSignIn(url: Self.login, finish: connect)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                HStack {
                    Button("Back") { signingIn = false }.actionStyle()
                    Spacer()
                    if !manual { Button("Trouble signing in?") { manual = true }.buttonStyle(.link) }
                }
            }.padding(18).frame(width: 560, height: 500)
        }
    }

    @ViewBuilder private var transferDetails: some View {
        if !session.progress.details.isEmpty {
            Text(verbatim: session.progress.details).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func connect(_ value: String) {
        guard signingIn else { return }
        signingIn = false
        code = ""
        session.load(library, code: value)
    }
}

private struct GenshinDownloadNotice: View {
    let arm: Bool
    let missingLoader: Bool

    var body: some View {
        if arm {
            Label("Experimental ARM64 mode uses DXMT in a separate profile. One player reported a steady 60 FPS on an M5. Performance may vary.", systemImage: "desktopcomputer")
                .fixedSize(horizontal: false, vertical: true)
        } else if missingLoader {
            Label("This engine lacks a Windows component Genshin Impact needs to start. Downloading the game won’t add it.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Experimental direct install from HoYoverse with English audio. Gameplay on Mac is unverified. Game protection may prevent launch.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct EpicInstallReview: View {
    @Environment(\.locale) private var locale
    let library: EpicLibrary
    let game: EpicLibrary.Game
    let wine: String
    let resume, update: Bool
    private var driverWarning: Bool {
        game.id == EpicLibrary.genshinID && !(library.standalone && GenshinARM.supported) && GenshinCompatibility.missingLoader(wine: wine)
    }
    private var confirmTitle: String {
        if resume { return localized("Resume") }
        if update { return localized("Update") }
        return driverWarning ? localized("Download anyway") : localized("Install")
    }
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var size: EpicLibrary.InstallSize?
    @State private var available: Int64?
    @State private var checking = true

    private var insufficient: Bool {
        size?.needsSpace(available: available, reusingFiles: resume || update) == true
    }

    private func amount(_ bytes: Int64?) -> String {
        guard let bytes else { return localized("Unavailable") }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                RoundedRectangle(cornerRadius: 10).fill(.teal.opacity(0.12))
                    .frame(width: 105, height: 140)
                    .overlay {
                        AsyncImage(url: game.cover) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { Image(systemName: "gamecontroller.fill").font(.title) }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 10) {
                    Text(game.title).font(.title2.bold()).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if checking {
                        ProgressView(localized("Checking %@…", game.title)).controlSize(.small)
                    } else {
                        LabeledContent(localized("Installed size"), value: amount(size?.disk_size)).fontWeight(.semibold)
                        LabeledContent(localized("Full download"), value: amount(size?.download_size))
                        Divider()
                        LabeledContent(localized("Available space"), value: amount(available))
                    }
                }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            }
            if game.id == EpicLibrary.genshinID {
                GenshinDownloadNotice(arm: library.standalone && GenshinARM.supported, missingLoader: driverWarning)
                if !checking && size == nil {
                    Text("Download size unavailable. Try again later.").foregroundStyle(.orange)
                }
            }
            if DirectX12.requires(game.title) && SpaceEngine.choice(library.spaceName) != .alloy {
                Label(DirectX12.advice, systemImage: "display").fixedSize(horizontal: false, vertical: true)
            }
            if insufficient {
                Text("Free up space before installing this game.").foregroundStyle(.orange)
            } else if !checking && (resume || update) {
                Text("These sizes are for the full game. Existing files can reduce the download.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: confirm)
                    .buttonStyle(.borderedProminent).disabled(checking || insufficient || (game.id == EpicLibrary.genshinID && size == nil))
            }
        }
        .padding(24).frame(width: 470).fixedSize(horizontal: false, vertical: true)
        .task {
            size = try? await library.installSize(game)
            available = library.availableBytes
            checking = false
        }
    }
}

private struct EpicGameCard: View {
    @Environment(\.locale) private var locale
    let game: EpicLibrary.Game
    let installed: LibraryApp?
    let resume, busy: Bool
    let install: () -> Void
    let play: (LibraryApp) -> Void
    let check: () -> Void
    let remove: () -> Void
    let achievements: () -> Void

    private var needsInstall: Bool {
        installed == nil || (game.id == EpicLibrary.genshinID && installed?.file.lastPathComponent != "GenshinImpact.exe")
    }

    private var action: String {
        resume ? localized("Resume") : needsInstall ? localized("Install") : localized("Play")
    }

    private func perform() {
        if let installed, !needsInstall, !resume { play(installed) } else { install() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: perform) {
                Rectangle().fill(LinearGradient(colors: [.indigo.opacity(0.4), .teal.opacity(0.18)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    .aspectRatio(3.0 / 4, contentMode: .fit)
                    .overlay {
                        AsyncImage(url: game.cover) { phase in
                            if let image = phase.image {
                                image.resizable().interpolation(.high).scaledToFill()
                            } else {
                                Image(systemName: "gamecontroller.fill").font(.largeTitle).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).accessibilityLabel(action + " " + game.title).disabled(busy)
            .overlay(alignment: .topTrailing) {
                Button(action: achievements) {
                    Image(systemName: "trophy.fill").foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(.black.opacity(0.7), in: Circle())
                }.buttonStyle(.plain).help("Achievements").accessibilityLabel("Achievements").padding(7)
            }
            Text(game.title).font(.headline).lineLimit(2, reservesSpace: true).help(game.title)
            HStack {
                Button(action: perform) {
                    Label(action, systemImage: needsInstall || resume ? "arrow.down.circle" : "play.fill")
                }.actionStyle(primary: true).disabled(busy)
                Spacer()
                Menu { actions } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(game.title)
            }
        }.contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        if !needsInstall { Button("Update", action: install).disabled(busy) }
        Button(action: achievements) { Label("Achievements", systemImage: "trophy") }
        Button("Check compatibility…", action: check)
        if let installed {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([installed.file]) }
        }
        if installed != nil || resume {
            Divider()
            Button(role: .destructive, action: remove) {
                Label("Uninstall game…", systemImage: "trash")
            }.disabled(busy)
        }
    }
}

private struct EpicSignIn: NSViewRepresentable {
    let url: URL
    let finish: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let finish: (String) -> Void
        init(finish: @escaping (String) -> Void) { self.finish = finish }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let url = webView.url, url.scheme == "https", url.host == "www.epicgames.com",
                  url.path == "/id/api/redirect" else { return }
            webView.evaluateJavaScript("document.body.innerText") { result, _ in
                guard webView.url == url, let response = result as? String,
                      let code = EpicLibrary.code(response) else { return }
                self.finish(code)
            }
        }
    }
}
