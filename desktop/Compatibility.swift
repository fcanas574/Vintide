import Foundation

enum Compatibility {
    struct Game: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let slug: String?
        let art: String?
        let year: Int?
        let rating: String?
        let steamID: UInt32?
        private struct Source: Decodable { let source, externalId: String }

        private enum CodingKeys: String, CodingKey {
            case id, ref, source, sourceLinks, name, slug, headerImage, coverImage, releaseYear, performanceRating, aggregatedPerformance
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decodeIfPresent(String.self, forKey: .ref) ?? values.decode(String.self, forKey: .id)
            let links = try values.decodeIfPresent([Source].self, forKey: .sourceLinks)
            let source = try values.decodeIfPresent(String.self, forKey: .source)
            let identifier = links?.first { $0.source == "steam" }?.externalId ?? (source == "steam" ? id : nil)
            steamID = identifier.flatMap { UInt32($0) }.flatMap { $0 > 0 ? $0 : nil }
            name = try values.decodeIfPresent(String.self, forKey: .name) ?? "Untitled game"
            slug = try values.decodeIfPresent(String.self, forKey: .slug)
            art = try values.decodeIfPresent(String.self, forKey: .headerImage) ?? values.decodeIfPresent(String.self, forKey: .coverImage)
            year = try values.decodeIfPresent(Int.self, forKey: .releaseYear)
            rating = try values.decodeIfPresent(String.self, forKey: .performanceRating) ?? values.decodeIfPresent(String.self, forKey: .aggregatedPerformance)
        }

        var cover: URL? {
            guard let art, let url = URL(string: art), url.scheme == "https", let host = url.host?.lowercased(),
                  host.hasSuffix(".steamstatic.com") || host == "images.igdb.com" else { return nil }
            return url
        }
        var page: URL {
            let home = URL(string: "https://macgamingdb.app")!
            guard let slug, !slug.isEmpty else { return home }
            return home.appending(path: "games").appending(component: slug)
        }
    }

    struct Report: Decodable, Identifiable, Sendable {
        let id, chipset, chipsetVariant, playMethod, performance: String
        let translationLayer, graphicsSettings, resolution, softwareVersion, createdAt: String?
        let fps: Double?

        var wineBased: Bool {
            switch playMethod.uppercased() {
            case "NATIVE", "PARALLELS": return false
            case "WINE", "SIKARUGIR": return true
            default: return ["DXVK", "DXMT", "D3D_METAL"].contains(translationLayer ?? "")
            }
        }
        var playable: Bool { ["EXCELLENT", "VERY_GOOD", "GOOD", "PLAYABLE"].contains(performance) }
        var chip: String {
            chipsetVariant == "BASE" ? chipset : chipset + " " + chipsetVariant.capitalized
        }
        var layer: String? {
            guard let translationLayer, translationLayer != "NONE" else { return nil }
            return translationLayer == "D3D_METAL" ? "D3DMetal" : translationLayer
        }
        var method: String { playMethod.replacingOccurrences(of: "_", with: " ").capitalized }
    }

    struct Details: Decodable, Sendable {
        let game: Game
        let reviews: [Report]

        var wineReports: Int { reviews.filter(\.wineBased).count }
        var wineCount: Int { reviews.filter { $0.wineBased && $0.playable }.count }
        var nativePlayable: Bool { reviews.contains { $0.playMethod == "NATIVE" && $0.playable } }
        var virtualPlayable: Bool { reviews.contains { $0.playMethod == "PARALLELS" && $0.playable } }

        func filtered(chip: String, method: String, layer: String) -> [Report] {
            reviews.filter { (chip.isEmpty || chip == $0.chip) &&
                (method.isEmpty || method == $0.method) && (layer.isEmpty || layer == $0.layer) }
        }
    }

    struct Page: Decodable, Sendable {
        let games: [Game]
        let nextOffset: Int?
        let hasNextPage: Bool
    }

    static func url(_ base: String, _ parameters: [String: String]) -> URL {
        var components = URLComponents(string: base)!
        components.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    private static let games = "https://macgamingdb.app/api/rest/games"

    private static func fetch<T: Decodable>(_ url: URL) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 18))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == "macgamingdb.app" else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func browse(_ query: String, offset: Int) async throws -> Page {
        if query.isEmpty {
            return try await fetch(url(games, ["limit": "18", "cursor": String(offset)]))
        }
        let results: [Game] = try await fetch(url(games + "/search", ["query": query]))
        return Page(games: results, nextOffset: nil, hasNextPage: false)
    }

    static func reports(_ game: Game) async throws -> Details {
        try await cache.lookup(game)
    }

    // Cards and the report sheet share in-flight requests. Limit background
    // lookups so quickly scrolling past covers does not flood the service.
    private static let cache = ReportCache()
    private actor ReportCache {
        private var recent: [String: (Date, Details)] = [:]
        private var pending: [String: Task<Details, Error>] = [:]

        func lookup(_ game: Game) async throws -> Details {
            while true {
                try Task.checkCancellation()
                if let (date, value) = recent[game.id], date.timeIntervalSinceNow > -600 { return value }
                if let task = pending[game.id] { return try await task.value }
                if pending.count < 2 { break }
                try await Task.sleep(for: .milliseconds(180))
            }
            let task = Task { try await loadReports(game) }
            pending[game.id] = task
            defer { pending[game.id] = nil }
            let result = try await task.value
            if recent.count >= 90, let oldest = recent.min(by: { $0.value.0 < $1.value.0 }) {
                recent.removeValue(forKey: oldest.key)
            }
            recent[game.id] = (Date(), result)
            return result
        }
    }

    private static func loadReports(_ game: Game) async throws -> Details {
        try await fetch(URL(string: games)!.appending(component: game.id))
    }
}
