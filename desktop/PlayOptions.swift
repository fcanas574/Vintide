import SwiftUI

struct MacLaunchers: View {
    let options: [MacLauncher]

    var body: some View {
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Mac launchers").font(.title3.bold())
                Text("Download the Mac app from its publisher. Check that the game has a Mac edition before buying.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    ForEach(options) { option in
                        Link(destination: option.download) {
                    Label(LocalizedStringKey(option.rawValue), systemImage: "arrow.up.right.square")
                                .padding(.horizontal, 14).padding(.vertical, 9).floatingBar()
                        }
                    }
                }
            }
        }
    }
}

struct PlayOptions: View {
    @Environment(\.locale) private var locale
    let game: Compatibility.Game
    let details: Compatibility.Details?
    let installed: Set<Launcher>
    let choose: (Launcher) -> Void
    @State private var product: GameStores.SteamProduct.Product?
    @State private var listings: GameStores.StoreMap?
    @State private var loading = false
    private var id: UInt32? { details?.game.steamID ?? game.steamID }
    private var stores: GameStores { GameStores(steamID: id, product: product, listings: listings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Where to get it").font(.headline)
                if loading { ProgressView().controlSize(.mini) }
                Spacer()
                Menu("Search stores") {
                    Link("Steam", destination: Compatibility.url("https://store.steampowered.com/search/", ["term": game.name]))
                    Link("Epic Games", destination: Compatibility.url("https://store.epicgames.com/en-US/browse", ["q": game.name]))
                    Link("GOG", destination: Compatibility.url("https://www.gog.com/en/games", ["query": game.name]))
                    Link("EA games", destination: Compatibility.url("https://duckduckgo.com/", ["q": "site:ea.com/games " + game.name]))
                    Link("Mac App Store", destination: Compatibility.url("https://apps.apple.com/us/mac/search", ["term": game.name]))
                }.menuStyle(.borderlessButton).fixedSize()
            }
            HStack(spacing: 13) {
                if let steam = stores.steam { Link("Steam ↗", destination: steam) }
                if let epic = stores.epic { Link("Epic Games ↗", destination: epic) }
                if let gog = stores.gog { Link("GOG ↗", destination: gog) }
                if let ea = stores.ea { Link("EA ↗", destination: ea) }
                if id == nil && details != nil {
                    Text("No matched listing. Try a store search.").foregroundStyle(.secondary)
                }
            }.font(.callout.weight(.medium))
            if product?.needsDX12 == true || DirectX12.requires(game.name, steamID: id) {
                Label(DirectX12.advice, systemImage: "display").fixedSize(horizontal: false, vertical: true)
            }
            if let platforms = product?.platforms {
                if platforms.mac {
                    Link("Steam lists a Mac version. Get Steam for Mac ↗",
                         destination: URL(string: "https://store.steampowered.com/about/")!)
                } else if platforms.windows {
                    Label("Steam lists a Windows version without a Mac edition.", systemImage: "display")
                }
            }
            if id != nil && !loading && (product == nil || listings == nil) {
                Text("Some store details are unavailable. Check the listing before buying.").foregroundStyle(.secondary)
            }
            if stores.needsEA {
                Link("Steam also lists the EA app as a requirement ↗", destination: MacLauncher.ea.download)
            }
            if stores.gog != nil {
                Link("Get GOG GALAXY for Mac ↗", destination: MacLauncher.galaxy.download)
            }
            if let details, !details.reviews.isEmpty {
                Divider()
                if details.wineCount > 0 {
                    Label(localized("Wine · %d of %d reports rated playable or better", details.wineCount, details.wineReports), systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold).foregroundStyle(.green)
                    if stores.steam != nil || stores.epic != nil {
                        Text("Try the Windows edition in Vintide").foregroundStyle(.secondary)
                        HStack {
                            if stores.steam != nil {
                                Button(installed.contains(.steam) ? localized("View Steam space") : localized("Set up Steam…")) { choose(.steam) }.buttonStyle(.bordered).foregroundStyle(.primary)
                            }
                            if stores.epic != nil {
                                Button(installed.contains(.epic) ? localized("Epic Library") : localized("Set up Epic…")) { choose(.epic) }.buttonStyle(.bordered).foregroundStyle(.primary)
                            }
                        }
                    }
                } else if details.wineReports > 0 {
                    Text("No Wine reports rated playable or better.").foregroundStyle(.secondary)
                }
                if details.nativePlayable {
                    Label("Native Mac reports · Check the store edition.", systemImage: "apple.logo")
                }
                if details.virtualPlayable {
                    Label("Parallels reports · Requires Windows in a virtual machine.", systemImage: "macwindow.on.rectangle")
                }
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
        .padding(12).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .task(id: id) {
            guard let id else { return }
            loading = true
            async let other = GameStores.otherStores(id)
            product = try? await GameStores.steamProduct(id)
            listings = try? await other
            loading = false
        }
    }
}
