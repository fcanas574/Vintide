import Foundation

enum Compatibility {
    struct Game: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let slug: String?
        let art: String?
        let year: Int?
        let rating: String?

        private enum CodingKeys: String, CodingKey {
            case id, ref, name, slug, headerImage, coverImage, releaseYear, performanceRating, aggregatedPerformance
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decodeIfPresent(String.self, forKey: .ref) ?? values.decode(String.self, forKey: .id)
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
        try await fetch(URL(string: games)!.appending(component: game.id))
    }
}
