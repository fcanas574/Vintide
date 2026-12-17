import SwiftUI
import UniformTypeIdentifiers

struct Welcome: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme
    @AppStorage("winePath") private var defaultWine = ""
    let spaces: [String]
    let installed: Set<Launcher>
    let initial: Launcher?
    let initialFile: URL?
    let browse: () -> Void
    let manual: () -> Void
    let viewSpace: (String) -> Void
    let start: (SetupPlan, Launcher?, URL?, Compatibility.Game?) -> Void

    enum Step { case search, ownership, stores, review }
    @State private var step = Step.search
    @State private var query = ""
    @State private var games: [Compatibility.Game] = []
    @State private var status = ""
    @State private var game: Compatibility.Game?
    @State private var details: Compatibility.Details?
    @State private var product: GameStores.SteamProduct.Product?
    @State private var checking = false
    @State private var launcher: Launcher?
    @State private var file: URL?
    @State private var plan = SetupPlan(engine: .stable, graphics: .standard)
    @State private var customized = false
    @State private var advanced = false
    private var needsDX12: Bool {
        if let game {
            return product?.needsDX12 == true || DirectX12.requires(game.name, steamID: details?.game.steamID ?? game.steamID)
        }
        return file.map { DirectX12.requires($0.deletingPathExtension().lastPathComponent) } ?? false
    }
    private var existing: Bool { launcher.map { spaces.contains($0.rawValue) } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if step != .search {
                    Button { back() } label: { Image(systemName: "chevron.left") }
                    .actionStyle().accessibilityLabel(localized("Back"))
                }
                if let game {
                    GameCover(game: game).frame(width: 90)
                    Text(game.name).font(.title3.bold()).lineLimit(2)
                } else {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                    Text("Welcome to Vintide").font(.headline)
                }
                Spacer()
                Button("Browse first", action: browse).buttonStyle(.link)
            }
            switch step {
            case .search: search
            case .ownership: ownership
            case .stores:
                if let game {
                    Text("Compare editions").font(.title.bold())
                    ScrollView {
                        PlayOptions(game: game, details: details, installed: installed, choose: select)
                        Text("Check the Mac requirements before buying. Once you own the game, go back and choose your library.")
                            .foregroundStyle(.secondary).padding(.top, 8)
                    }
                }
            case .review: review
            }
            Spacer(minLength: 0)
            HStack {
                Link("MacGamingDB ↗", destination: game?.page ?? URL(string: "https://macgamingdb.app")!)
                Spacer()
                if step == .search || Engine.available.isEmpty {
                    Button("Choose an engine manually…", action: manual).buttonStyle(.link)
                }
            }.font(.callout)
        }
        .padding(26).frame(width: 576, height: 520, alignment: .topLeading)
        .background(LinearGradient(colors: [.teal.opacity(0.15), .clear, .indigo.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .onAppear {
            if let initialFile { file = initialFile; reviewPlan() }
            else if let initial { select(initial) }
        }
        .task(id: game?.id) {
            guard let game else { return }
            let result = try? await Compatibility.reports(game)
            guard !Task.isCancelled else { return }
            details = result
            if !customized { recommend() }
            if let id = result?.game.steamID ?? game.steamID {
                let info = try? await GameStores.steamProduct(id)
                guard !Task.isCancelled else { return }
                product = info
                if !customized { recommend() }
            }
            checking = false
        }
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What do you want to play?").font(.largeTitle.bold())
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search games on MacGamingDB", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel(localized("Clear search"))
                }
            }.padding(12).floatingBar()
            ScrollView {
                if !status.isEmpty { Text(status).foregroundStyle(.secondary).padding(.top, 32) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                    ForEach(games) { match in
                        Button {
                            checking = true
                            game = match
                            step = .ownership
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                GameCover(game: match)
                                Text(match.name).font(.callout.weight(.medium)).lineLimit(1)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(match.name)
                    }
                }
            }
            .task(id: query) {
                games = []
                status = localized("Looking up games…")
                do {
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !term.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
                    let page = try await Compatibility.browse(term, offset: 0)
                    try Task.checkCancellation()
                    games = page.games
                    status = games.isEmpty ? localized("No matches. Try another title or choose a launcher below.") : ""
                } catch {
                    if !Task.isCancelled { status = localized("Game search is offline. You can still choose a launcher or file.") }
                }
            }
            Text("Or choose a library or file").font(.headline)
            choices
        }
    }

    private var choices: some View {
        HStack(spacing: 10) {
            ForEach(Launcher.allCases) { item in
                Button { select(item) } label: {
                    shortcut(item == .steam ? "Steam" : "Epic Games", icon: item == .steam ? "gamecontroller" : "shield")
                }
            }
            Button {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = ["exe", "msi", "lnk"].compactMap { UTType(filenameExtension: $0) }
                if panel.runModal() == .OK, let url = panel.url {
                    file = url
                    launcher = nil
                    reviewPlan()
                }
            } label: { shortcut("Windows file…", icon: "folder") }
            .help(localized("Open an EXE, MSI or Windows shortcut"))
        }.buttonStyle(.plain)
    }

    private func shortcut(_ title: String, icon: String) -> some View {
        HStack {
            Image(systemName: icon)
            Text(localized(title))
        }.font(.body.weight(.medium))
            .foregroundStyle(scheme == .dark ? Color.white : Color.black).frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(.teal.opacity(0.1), in: Capsule()).floatingBar().contentShape(Capsule())
    }

    @ViewBuilder private var evidence: some View {
        if game != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let details, details.wineCount > 0 {
                    Label(localized("%d of %d Wine reports rated playable or better", details.wineCount, details.wineReports),
                          systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if checking && details == nil {
                    Text("Checking community reports…")
                } else {
                    Label(details == nil ? localized("Reports unavailable. Compatibility is unknown.") :
                            localized("No playable Wine reports found. This game may not run."), systemImage: "questionmark.circle")
                }
                if checking && details != nil {
                    Text("Checking Steam for a Mac edition…").foregroundStyle(.secondary)
                }
                if product?.platforms?.mac == true {
                    Link("Steam lists a Mac version. Get Steam for Mac ↗", destination: URL(string: "https://store.steampowered.com/about/")!)
                } else if details?.nativePlayable == true {
                    Text("Players report a native Mac edition. Check your store first.")
                }
                if launcher == .steam && product?.drm_notice?.localizedCaseInsensitiveContains("EA app") == true {
                    Text("Steam also requires the EA app for this game.")
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ownership: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Where do you own it?").font(.title.bold())
                evidence
                Text("Choose your Windows library or an installer you already have.").foregroundStyle(.secondary)
                choices
                Divider()
                Button { step = .stores } label: {
                    Label("I haven’t bought it yet", systemImage: "bag")
                }.actionStyle(primary: true).controlSize(.large)
                Text("Compare store listings and check for a Mac version.").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(launcher.map { localized("Set up %@", $0.title) } ?? file?.lastPathComponent ?? localized("Windows app"))
                .font(.title.bold()).lineLimit(1)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    evidence
                    if needsDX12 && plan.engine != .alloy {
                        Label(DirectX12.advice, systemImage: "display").fixedSize(horizontal: false, vertical: true)
                    }
                    if Engine.available.isEmpty {
                        Text("These downloads require Rosetta. Choose a compatible local engine or browse first.")
                    } else if existing {
                        Text("Continue with the settings saved in this space. You can change them from your library.")
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(customized ? "Your settings" : "Suggested for this Mac").font(.headline)
                            let download = plan.engine.installed ? localized("Engine installed") : localized("%@ engine download", plan.engine.size)
                            if plan.engine == .alloy {
                                Text(verbatim: "Alloy · " + localized("Experimental · DirectX 11 & 12") + " · " + download)
                            } else if plan.engine == .wineDXVK {
                                Text(localized("%@ · %@", plan.engine.rawValue, download))
                            } else {
                                Text(localized("%@ · %@ · %@", plan.engine.rawValue, plan.graphics.rawValue, download))
                            }
                            if launcher == .epic {
                                Text("Use Epic Library in Vintide to install games.")
                            } else if file != nil {
                                Text("We’ll check for nearby dependencies before opening your file in a new space.")
                            } else if !needsDX12 {
                                Text(game == nil ? localized("A starting point for Windows games. You can change these settings in the Steam space.") :
                                    localized("We prioritize playable Wine reports for your chip when available. Results vary by game."))
                            }
                            DisclosureGroup("Customize", isExpanded: $advanced) {
                                Picker("Engine", selection: Binding(get: { plan.engine }, set: { value in
                                    customized = true
                                    plan.engine = value
                                    if value == .wineDXVK { plan.graphics = .dxvk }
                                    else if value == .stable || value == .alloy { plan.graphics = .standard }
                                    else { plan.graphics = SetupPlan.suggested(for: launcher, details: details, needsDX12: needsDX12)?.graphics ?? .standard }
                                })) {
                                    ForEach(Engine.options(for: launcher?.rawValue).filter { $0 != .alloy || !defaultWine.isEmpty }) { Text($0.rawValue).tag($0) }
                                }
                                if plan.engine == .sikarugir {
                                    Picker("Graphics", selection: Binding(get: { plan.graphics }, set: { customized = true; plan.graphics = $0 })) {
                                        ForEach(GraphicsLayer.allCases.filter(\.available)) { Text($0.rawValue).tag($0) }
                                    }
                                }
                            }
                            if plan.engine == .sikarugir && !GraphicsStore.ready(plan.graphics) {
                                Text(localized("Graphics download · %@", plan.graphics.downloadSize)).font(.caption)
                            }
                            if plan.graphics == .d3dMetal {
                                Link("Review Apple’s Game Porting Toolkit license ↗", destination: URL(string: "https://github.com/user-attachments/files/23971305/License.pdf")!)
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
                    }
                    if launcher == .epic {
                        Text("Vintide checks Visual C++ in your game space. Follow any Microsoft prompts, then sign in to Epic Library.")
                    } else if launcher == .steam {
                        Text("Follow any Microsoft and launcher prompts. Sign in and install the game from your library.")
                    }
                    #if arch(arm64)
                    Text("Requires Rosetta. Additional downloads may apply.").font(.caption).foregroundStyle(.secondary)
                    #endif
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !Engine.available.isEmpty {
                Button {
                    start(plan, launcher, file, game)
                } label: {
                    Text(launcher == .epic ? (existing ? localized("Continue setup") : localized("Create space and open Epic Library")) :
                         launcher == nil ? localized("Create space and open file") : localized("Start setup"))
                        .fontWeight(.semibold).padding(.horizontal, 12)
                }.actionStyle(primary: true).controlSize(.large)
            }
        }
    }

    private func recommend() {
        if let suggestion = SetupPlan.suggested(for: launcher, details: details, needsDX12: needsDX12) { plan = suggestion }
    }

    private func select(_ item: Launcher) {
        if installed.contains(item) { viewSpace(item.rawValue); return }
        file = nil
        launcher = item
        reviewPlan()
    }

    private func reviewPlan() {
        advanced = false
        customized = false
        recommend()
        step = .review
    }

    private func back() {
        if step == .ownership || game == nil {
            game = nil
            details = nil
            product = nil
            step = .search
        } else { step = .ownership }
        launcher = nil
        file = nil
    }
}
