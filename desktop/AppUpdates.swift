import Foundation
import Combine

struct AppRelease: Decodable, Sendable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool

    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private static func components(_ version: String) throws -> [Int] {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3, parts.count == 3, numbers.allSatisfy({ $0 >= 0 }),
              numbers.map(String.init).joined(separator: ".") == version else {
            throw URLError(.cannotParseResponse)
        }
        return numbers
    }

    func newerVersion(than installed: String) throws -> String? {
        guard !draft, !prerelease, tag_name.hasPrefix("v") else { throw URLError(.cannotParseResponse) }
        let version = String(tag_name.dropFirst())
        return try Self.components(installed).lexicographicallyPrecedes(Self.components(version)) ? version : nil
    }

    static func latest() async throws -> AppRelease {
        let url = URL(string: "https://api.github.com/repos/fcanas574/Vintide/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue("Vintide/" + current, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(AppRelease.self, from: data)
    }
}

@MainActor final class AppUpdates: ObservableObject {
    enum Status: Equatable { case idle, checking, current, available(String), failed }
    @Published private(set) var status = Status.idle
    @Published var dismissed = false
    static let automaticKey = "automaticUpdateChecks"
    private let defaults: UserDefaults
    private let installed: String
    private let fetch: () async throws -> AppRelease
    private let lastCheck = "lastAppUpdateCheck"
    private let knownRelease = "latestAppRelease"
    private let interval: TimeInterval = 24 * 60 * 60

    init(defaults: UserDefaults = .standard, installed: String = AppRelease.current,
         fetch: @escaping () async throws -> AppRelease = AppRelease.latest) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
    }

    func check(automatic: Bool = false) async {
        guard status != .checking, !Task.isCancelled else { return }
        if automatic {
            guard defaults.object(forKey: Self.automaticKey) as? Bool ?? true else { return }
            if let last = defaults.object(forKey: lastCheck) as? Date,
               (0..<interval).contains(Date().timeIntervalSince(last)) {
                if status == .idle, let tag = defaults.string(forKey: knownRelease) {
                    let release = AppRelease(tag_name: tag, draft: false, prerelease: false)
                    if let result = try? release.newerVersion(than: installed).map(Status.available) ?? .current {
                        status = result
                    }
                }
                return
            }
        }
        let previous = status
        status = .checking
        if automatic { defaults.set(Date(), forKey: lastCheck) }
        do {
            let release = try await fetch()
            try Task.checkCancellation()
            let newer = try release.newerVersion(than: installed)
            defaults.set(Date(), forKey: lastCheck)
            defaults.set(release.tag_name, forKey: knownRelease)
            status = newer.map(Status.available) ?? .current
            dismissed = false
        } catch {
            if Task.isCancelled {
                if automatic { defaults.removeObject(forKey: lastCheck) }
                status = previous
            } else {
                if automatic { defaults.removeObject(forKey: knownRelease) }
                status = .failed
            }
        }
    }

    func monitor() async {
        while !Task.isCancelled {
            await check(automatic: true)
            let elapsed = (defaults.object(forKey: lastCheck) as? Date).map { Date().timeIntervalSince($0) } ?? interval
            let delay = (0..<interval).contains(elapsed) ? interval - elapsed : 3600
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        }
    }
}
