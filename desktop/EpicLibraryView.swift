import SwiftUI
import WebKit

struct EpicLibraryView: View {
    let library: EpicLibrary
    let play: (LibraryApp) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var games: [EpicLibrary.Game] = []
    @State private var installed: [LibraryApp] = []
    @State private var query = ""
    @State private var signingIn = false
    @State private var connected = false
    @State private var loaded = false
    @State private var task: Task<Void, Never>?
    @State private var status = ""
    @State private var progress: Double?
    @State private var failure: String?
    @State private var code = ""
    @State private var manual = false

    static let login = URL(string: "https://www.epicgames.com/id/login?redirectUrl=https%3A%2F%2Fwww.epicgames.com%2Fid%2Fapi%2Fredirect%3FclientId%3D34a02cf8f4414e29b15921876da36f9a%26responseType%3Dcode")!

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Epic Library").font(.title.bold())
                Spacer()
                if connected && task == nil {
                    Button("Refresh") { load() }.actionStyle()
                    Button("Sign out") {
                        work(localized("Signing out…")) {
                            try await library.disconnect()
                            games = []
                            connected = false
                            loaded = false
                        }
                    }.actionStyle()
                }
                if task != nil {
                    Button("Cancel") { task?.cancel() }.actionStyle()
                } else {
                    Button("Done") { dismiss() }.actionStyle().keyboardShortcut(.cancelAction)
                }
            }
            if let failure {
                Text(failure).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if task != nil {
                Spacer()
                VStack(spacing: 12) {
                    Text(status).font(.headline).lineLimit(2)
                    ProgressView(value: progress, total: 100).progressViewStyle(.linear)
                    if let progress { Text(progress / 100, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                }.padding(.horizontal, 32)
                Spacer()
            } else if signingIn {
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
                    Button("Back") { signingIn = false; manual = false; code = "" }.actionStyle()
                    Spacer()
                    if !manual { Button("Trouble signing in?") { manual = true }.buttonStyle(.link) }
                }
            } else if !connected {
                Spacer()
                VStack(spacing: 15) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 46)).foregroundStyle(.teal)
                    Text("Install your Epic games here").font(.title2.bold())
                    Text("Download games you own straight into this space. This avoids the Windows launcher’s DP-07 folder error.")
                    Text("Sign in with Epic to see your library. Vintide uses Legendary as a background helper and keeps a separate sign-in on this Mac.")
                        .foregroundStyle(.secondary)
                    Button("Sign in with Epic") {
                        work(localized("Preparing Epic Library…")) {
                            _ = try await EpicLibrary.prepare()
                            signingIn = true
                        }
                    }.actionStyle(primary: true).controlSize(.large)
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 38)
                Spacer()
            } else {
                TextField("Search your games", text: $query).textFieldStyle(.roundedBorder)
                let matches = games.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty && loaded { Text("No matching Windows games.").foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(matches) { game in
                            HStack {
                                Text(game.title).font(.headline).lineLimit(2)
                                Spacer()
                                if let app = installed.first(where: { $0.epicID == game.id }) {
                                    Button("Update") { install(game) }.actionStyle()
                                    Button("Play") { dismiss(); play(app) }.actionStyle(primary: true)
                                } else {
                                    Button("Install") { install(game) }.actionStyle(primary: true)
                                }
                            }.padding(12).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                Text("Games install in C:\\Vintide Games. Use Vintide to play them. Some games require additional services.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(22).frame(width: 560, height: 500)
        .background(LinearGradient(colors: [.indigo.opacity(0.10), .clear], startPoint: .topTrailing, endPoint: .bottomLeading))
        .interactiveDismissDisabled(task != nil)
        .onAppear {
            connected = library.connected
            if connected { load() }
        }
    }

    private func work(_ message: String, action: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        failure = nil
        progress = nil
        status = message
        task = Task { @MainActor in
            defer { task = nil; connected = library.connected }
            do { try await action() }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func load() {
        work(localized("Loading your games…")) { try await refresh() }
    }

    private func refresh() async throws {
        games = try await library.list()
        installed = library.installed()
        loaded = true
    }

    private func connect(_ value: String) {
        guard signingIn else { return }
        signingIn = false
        code = ""
        manual = false
        work(localized("Connecting to Epic…")) {
            try await library.signIn(value)
            status = localized("Loading your games…")
            try await refresh()
        }
    }

    private func install(_ game: EpicLibrary.Game) {
        work(localized("Downloading %@", game.title)) {
            try await library.install(game) { value in
                Task { @MainActor in progress = value }
            }
            installed = library.installed()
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
