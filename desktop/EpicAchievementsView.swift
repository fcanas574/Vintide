import SwiftUI

struct EpicAchievementsView: View {
    let library: EpicLibrary
    let game: EpicLibrary.Game
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var catalogLocale = ""
    @State private var badges: [EpicAchievements.Badge] = []
    @State private var earned: [String: EpicAchievements.Unlock]?
    @State private var loading = true
    @State private var failed = false
    @State private var progressMessage: String?
    @State private var showProgress = false
    @State private var retry = 0

    private var unlocked: [EpicAchievements.Badge] {
        badges.filter { earned?[$0.id] != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "trophy.fill").font(.largeTitle).foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Achievements").font(.title.bold())
                    Text(game.title).font(.headline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
            }
            if !badges.isEmpty {
                let total = badges.reduce(0) { $0 + ($1.XP ?? 0) }
                HStack {
                    if earned != nil {
                        let xp = unlocked.reduce(0) { $0 + ($1.XP ?? 0) }
                        Text(verbatim: "\(unlocked.count) / \(badges.count)   ·   \(xp) / \(total) XP")
                    } else {
                        Text(verbatim: "\(badges.count)   ·   \(total) XP")
                    }
                    Spacer()
                    Button(showProgress ? localized("Refresh") : localized("Show my progress")) {
                        showProgress = true
                        retry += 1
                    }.buttonStyle(.bordered).disabled(loading)
                }.font(.headline).monospacedDigit()
                if earned != nil {
                    ProgressView(value: Double(unlocked.count), total: Double(badges.count))
                }
                if let progressMessage {
                    Text(progressMessage)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if loading { ProgressView().controlSize(.small) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(badges) { badge in
                            row(badge, unlock: earned?[badge.id])
                        }
                    }
                }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    if loading { ProgressView() }
                    else if failed {
                        Text("Couldn’t load achievements.")
                        Button("Try again") { retry += 1 }.buttonStyle(.bordered)
                    } else {
                        Text("Epic lists no achievements for this game.").foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity)
                Spacer()
            }
        }.padding(22).frame(width: 570, height: 510)
        .task(id: "\(locale.identifier)-\(retry)") { await load() }
    }

    private func load() async {
        guard let namespace = game.metadata?.namespace, EpicLibrary.valid(namespace) else {
            failed = true
            loading = false
            return
        }
        loading = true
        failed = false
        progressMessage = nil
        earned = nil
        defer { if !Task.isCancelled { loading = false } }
        let selected = UserDefaults.standard.string(forKey: AppLanguage.key) ?? ""
        let code = AppLanguage.choices.contains(selected) ? selected : (Bundle.main.preferredLocalizations.first ?? "en")
        let languages = ["en":"en-US", "es":"es-ES", "zh-Hans":"zh-CN", "zh-Hant":"zh-TW"]
        do {
            if badges.isEmpty || catalogLocale != code {
                let items = try await EpicAchievements.catalog(namespace, locale: languages[code] ?? code)
                try Task.checkCancellation()
                catalogLocale = code
                badges = items
            }
            if showProgress && !badges.isEmpty {
                do {
                    let progress = try await EpicAchievements.progress(namespace, library: library)
                    try Task.checkCancellation()
                    if let progress {
                        let matches = EpicAchievements.match(progress, to: badges)
                        earned = matches.isEmpty && !progress.isEmpty ? nil : matches
                        if matches.count != progress.count {
                            progressMessage = localized("Some unlocks don’t match Epic’s current achievement list.")
                        }
                    } else {
                        progressMessage = localized("Epic returned no progress record for this game. If you’ve earned achievements, try again later.")
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    if let issue = error as? URLError, issue.code == .userAuthenticationRequired {
                        progressMessage = localized("Epic didn’t return your progress. Refresh Epic Library and try again.")
                    } else if let issue = error as? URLError, [.notConnectedToInternet, .timedOut, .networkConnectionLost].contains(issue.code) {
                        progressMessage = localized("Epic couldn’t connect. Check your internet connection or sign in again.")
                    } else {
                        progressMessage = localized("Couldn’t load your achievement progress. Try again later.")
                    }
                }
            }
        } catch {
            if !Task.isCancelled { failed = true; badges = [] }
        }
    }

    private func row(_ badge: EpicAchievements.Badge, unlock: EpicAchievements.Unlock?) -> some View {
        let won = unlock != nil
        let hidden = !won && badge.hidden == true
        let title = won ? badge.unlockedDisplayName : badge.lockedDisplayName
        let detail = won ? badge.unlockedDescription : badge.lockedDescription
        return HStack(spacing: 14) {
            AsyncImage(url: badge.icon(unlocked: won)) { phase in
                if let image = phase.image { image.resizable().scaledToFit() }
                else { Image(systemName: hidden ? "lock.fill" : "trophy").font(.title2) }
            }.frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(hidden || title?.isEmpty != false ? localized("Hidden achievement") : title ?? "").font(.headline)
                if !hidden, let detail, !detail.isEmpty {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if won {
                    Label("Unlocked", systemImage: "checkmark.circle.fill").font(.caption.bold()).foregroundStyle(.green)
                }
            }
            Spacer()
            if let xp = badge.XP { Text(verbatim: "\(xp) XP").font(.callout.bold()).fixedSize() }
        }.padding(12).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }
}
