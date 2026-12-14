import SwiftUI

private struct Rating: View {
    @Environment(\.locale) private var locale
    let value: String
    private var color: Color {
        switch value {
        case "EXCELLENT", "VERY_GOOD": return .teal
        case "GOOD": return .teal
        case "PLAYABLE": return .blue
        case "BARELY_PLAYABLE": return .orange
        case "UNPLAYABLE": return .red
        default: return .secondary
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(localized(value.replacingOccurrences(of: "_", with: " ").capitalized))
                .font(.caption.weight(.medium))
        }
    }
}

struct GameCover: View {
    let game: Compatibility.Game
    var body: some View {
        Rectangle().fill(.teal.opacity(0.09)).aspectRatio(2.14, contentMode: .fit)
            .overlay {
                AsyncImage(url: game.cover) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "gamecontroller.fill").font(.title).foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

private struct CommunityLinks: View {
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            Text("Search elsewhere").foregroundStyle(.secondary)
            Link("Sikarugir discussions", destination: Compatibility.url(
                "https://github.com/orgs/Sikarugir-App/discussions", ["discussions_q": title]))
            Link("Wine AppDB", destination: Compatibility.url(
                "https://duckduckgo.com/", ["q": "site:appdb.winehq.org " + title]))
        }.font(.callout)
    }
}

private struct GameCard: View {
    let game: Compatibility.Game
    @State private var reports: Compatibility.Details?

    var body: some View {
        let wine = (reports?.wineCount ?? 0) > 0
        VStack(alignment: .leading, spacing: 6) {
            GameCover(game: game)
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        if wine { Label("Wine", systemImage: "checkmark.circle.fill").foregroundStyle(.white).padding(5).background(Color(red: 0.04, green: 0.40, blue: 0.24), in: Capsule()) }
                        if reports?.nativePlayable == true {
                            Text("Mac").padding(5).background(.black.opacity(0.8), in: Capsule())
                        }
                        if reports?.virtualPlayable == true {
                            Text("Parallels").padding(5).background(.black.opacity(0.8), in: Capsule())
                        }
                    }.foregroundStyle(.white).font(.caption.bold()).padding(6)
                }
            Text(game.name).font(.headline).lineLimit(1)
            HStack {
                if let rating = reports?.game.rating ?? game.rating { Rating(value: rating) }
                else { Text("Check reports").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if (reports?.game.steamID ?? game.steamID) != nil {
                    Text("Steam").font(.caption).foregroundStyle(.secondary)
                } else if let year = game.year {
                    Text(String(year)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(7)
        .background(.green.opacity(wine ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(.green.opacity(wine ? 0.40 : 0)))
        .contentShape(Rectangle())
        .task(id: game.id) {
            do {
                try await Task.sleep(for: .milliseconds(320))
                reports = try await Compatibility.reports(game)
            } catch { /* The detail sheet offers a retry if lookup failed. */ }
        }
    }
}

struct CompatibilityView: View {
    @Environment(\.locale) private var locale
    @Binding var search: String
    let installed: Set<Launcher>
    let openLauncher: (Launcher) -> Void
    @State private var requestedLauncher: Launcher?
    @State private var games = [Compatibility.Game]()
    @State private var next: Int?
    @State private var offset = 0
    @State private var loading = true
    @State private var failed = false
    @State private var revision = 0
    @State private var selected: Compatibility.Game?
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Compatibility").font(.largeTitle.bold())
                Spacer()
                Link(destination: URL(string: "https://macgamingdb.app")!) {
                    Label("MacGamingDB", systemImage: "arrow.up.right.square")
                }
            }
            Text("Green means someone reported playable results with Wine. Results in Vintide may differ.")
                .foregroundStyle(.secondary)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search games on MacGamingDB", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 14).padding(.vertical, 10).floatingBar()
            if !query.isEmpty { CommunityLinks(title: query) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !games.isEmpty {
                        Text(query.isEmpty ? localized("Community ratings") : localized("Select a game to check reports")).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 10)], spacing: 19) {
                            ForEach(games) { game in
                                Button { selected = game } label: {
                                    GameCard(game: game)
                                }.buttonStyle(.plain).help(localized("View reports for %@", game.name))
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        if loading { ProgressView().controlSize(.small) }
                        else if failed {
                            Text("Couldn’t load games.").foregroundStyle(.secondary)
                            Button("Retry") { revision += 1 }.actionStyle()
                        } else if games.isEmpty {
                            Text("No matches. Try a shorter title.").foregroundStyle(.secondary)
                        } else if let next {
                            Button("Load more games") { offset = next }.actionStyle()
                        }
                        Spacer()
                    }.padding(.vertical)
                }
            }.id(query)
        }
        .padding(24)
        .task(id: query) { offset = 0 }
        .task(id: "\(revision):\(offset):\(query)") {
            if !query.isEmpty && offset != 0 { return }
            let term = query
            let start = offset
            if start == 0 { games = []; next = nil }
            loading = true
            failed = false
            do {
                if !term.isEmpty { try await Task.sleep(for: .milliseconds(450)) }
                let page = try await Compatibility.browse(term, offset: start)
                try Task.checkCancellation()
                var seen = Set(games.map(\.id))
                games += page.games.filter { seen.insert($0.id).inserted }
                next = page.hasNextPage ? page.nextOffset : nil
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
        .sheet(item: $selected, onDismiss: {
            if let requestedLauncher {
                self.requestedLauncher = nil
                openLauncher(requestedLauncher)
            }
        }) { game in
            ReportSheet(installed: installed, choose: { launcher in
                requestedLauncher = launcher
                selected = nil
            }, game: game)
        }
    }
}

private struct ReportSheet: View {
    @Environment(\.locale) private var locale
    let installed: Set<Launcher>
    let choose: (Launcher) -> Void
    let game: Compatibility.Game
    @Environment(\.dismiss) private var dismiss
    @State private var details: Compatibility.Details?
    @State private var chip = ""
    @State private var method = ""
    @State private var layer = ""
    @State private var failed = false
    @State private var revision = 0

    private func filter(_ label: String, _ values: [String], _ selection: Binding<String>) -> some View {
        Picker(localized(label), selection: selection) {
            Text(localized(label)).tag("")
            ForEach(Set(values).sorted(), id: \.self) { Text($0).tag($0) }
        }.labelsHidden().disabled(values.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 15) {
                GameCover(game: game).frame(width: 145)
                VStack(alignment: .leading, spacing: 5) {
                    Text(game.name).font(.title2.bold()).lineLimit(2)
                    Link("View on MacGamingDB ↗", destination: (details?.game ?? game).page)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.bordered).foregroundStyle(.primary).keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PlayOptions(game: game, details: details, installed: installed, choose: choose)
                    if let details {
                        let reviews = details.reviews
                        let matches = details.filtered(chip: chip, method: method, layer: layer)
                        if !reviews.isEmpty {
                            HStack {
                                filter("All chips", reviews.map(\.chip), $chip)
                                filter("All methods", reviews.map(\.method), $method)
                                filter("All layers", reviews.compactMap(\.layer), $layer)
                            }
                            Text(localized("%d of %d community reports", matches.count, reviews.count)).font(.headline)
                        }
                        if matches.isEmpty {
                            Text(reviews.isEmpty ? localized("No reports yet for this game.") : localized("No reports match these filters."))
                                .foregroundStyle(.secondary)
                            if !reviews.isEmpty {
                                Button("Clear filters") { chip = ""; method = ""; layer = "" }.actionStyle()
                            }
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(matches.sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }) { report in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 5) {
                                            let method = [report.method, report.softwareVersion].compactMap { $0 }.joined(separator: " ")
                                            Text([report.chip, method, report.layer].compactMap { $0 }.joined(separator: " · "))
                                                .font(.headline)
                                            Text([report.resolution, report.graphicsSettings?.capitalized,
                                                  report.createdAt.map { String($0.prefix(10)) }]
                                                .compactMap { $0 }.joined(separator: " · "))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 5) {
                                            if let fps = report.fps { Text("\(fps.formatted()) FPS").font(.headline.monospacedDigit()) }
                                            Rating(value: report.performance)
                                        }
                                    }.padding(.vertical, 11).padding(.horizontal, 8)
                                        .background(.green.opacity(report.wineBased && report.playable ? 0.09 : 0),
                                                    in: RoundedRectangle(cornerRadius: 10))
                                    Divider()
                                }
                            }
                        }
                    } else if failed {
                        Text("Couldn’t load reports for this game.").foregroundStyle(.secondary)
                        Button("Retry") { revision += 1 }.actionStyle()
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.padding(.trailing, 6)
            }
            Text("Reports reflect the listed setups. To try a layer, open your space and select Graphics with Sikarugir.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            CommunityLinks(title: game.name)
        }
        .frame(width: 520, height: 500).padding(24)
        .task(id: revision) {
            failed = false
            do { details = try await Compatibility.reports(game) }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}
