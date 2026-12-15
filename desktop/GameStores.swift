import Foundation

enum MacLauncher: String, CaseIterable, Identifiable {
    case ea = "EA app"
    case galaxy = "GOG GALAXY"
    var id: String { rawValue }
    var download: URL {
        switch self {
        case .ea: return URL(string: "https://www.ea.com/ea-app")!
        case .galaxy: return URL(string: "https://www.gog.com/galaxy")!
        }
    }
}

struct GameStores: Sendable {
    struct SteamProduct: Decodable {
        let success: Bool
        let data: Product?
        struct Product: Decodable {
            struct Platforms: Decodable {
                let mac: Bool
                let windows: Bool
            }
            // Steam sometimes returns an empty array instead of an object.
            struct Requirements: Decodable {
                let minimum: String?
                enum Key: CodingKey { case minimum }
                init(from decoder: Decoder) throws {
                    let fields = try? decoder.container(keyedBy: Key.self)
                    minimum = try? fields?.decode(String.self, forKey: .minimum)
                }
            }
            let pc_requirements: Requirements?
            var needsDX12: Bool {
                guard let html = pc_requirements?.minimum else { return false }
                let rows = html.replacingOccurrences(of: #"(?i)<(?:br\b[^>]*|/li)>"#, with: "\n", options: .regularExpression)
                    .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
                    .replacingOccurrences(of: "&nbsp;", with: " ")
                return rows.split(whereSeparator: \.isNewline).contains {
                    $0.range(of: #"(?i)^\s*DirectX\s*:\s*(?:Version\s*)?12(?:\.0)?\s*$"#, options: .regularExpression) != nil
                }
            }
            let platforms: Platforms?
            let drm_notice: String?
            let website: String?
        }
    }

    struct StoreMap: Decodable {
        struct Results: Decodable {
            struct Row: Decodable {
                struct Identifier: Decodable { let value: String }
                let epic, gog: Identifier?
            }
            let bindings: [Row]
        }
        let results: Results
    }

    let steamID: UInt32?
    var product: SteamProduct.Product?
    var listings: StoreMap?

    var steam: URL? { steamID.flatMap { URL(string: "https://store.steampowered.com/app/\($0)/") } }
    var epic: URL? {
        guard let id = listings?.results.bindings.compactMap({ $0.epic?.value }).first,
              Self.validSlug(id) else { return nil }
        return URL(string: "https://store.epicgames.com/p/\(id)")
    }
    var gog: URL? {
        guard let id = listings?.results.bindings.compactMap({ $0.gog?.value }).first,
              id.hasPrefix("game/"), Self.validSlug(String(id.dropFirst(5))) else { return nil }
        return URL(string: "https://www.gog.com/en/\(id)")
    }
    var ea: URL? {
        guard let raw = product?.website, let page = URL(string: raw),
              page.scheme == "https", let host = page.host?.lowercased(),
              host == "ea.com" || host == "www.ea.com", page.path.hasPrefix("/games/") else { return nil }
        return page
    }
    var needsEA: Bool { product?.drm_notice?.localizedCaseInsensitiveContains("EA app") == true }

    private static func validSlug(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
    }

    private static func request<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 9)
        request.setValue("Vintide/0.8.5 (https://github.com/fcanas574/Vintide)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func steamProduct(_ id: UInt32) async throws -> SteamProduct.Product? {
        let url = Compatibility.url("https://store.steampowered.com/api/appdetails",
                                    ["appids": String(id), "filters": "basic,platforms,pc_requirements", "l": "english"])
        let response: [String: SteamProduct] = try await request(url)
        guard let entry = response[String(id)], entry.success else { return nil }
        if let product = entry.data, product.pc_requirements?.minimum != nil {
            DirectX12.remember(product.needsDX12, id: id)
        }
        return entry.data
    }

    // Join stores by Wikidata's Steam application ID. Similar titles can be different games.
    static func otherStores(_ id: UInt32) async throws -> StoreMap {
        let query = """
        SELECT ?epic ?gog WHERE {
          ?item wdt:P1733 "\(id)".
          OPTIONAL { ?item wdt:P6278 ?epic }
          OPTIONAL { ?item wdt:P2725 ?gog }
        } LIMIT 4
        """
        return try await request(Compatibility.url("https://query.wikidata.org/sparql",
                                                    ["format": "json", "query": query]))
    }
}

// Reuse explicit minimum requirements from store lookups. Launching a game
// never has to contact Steam or wait for a store response.
enum DirectX12 {
    static func remember(_ required: Bool, id: UInt32, defaults: UserDefaults = .standard) {
        let key = "dx12.minimum.\(id)"
        if required { defaults.set(Date(), forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    static func requires(_ title: String, steamID: UInt32? = nil, defaults: UserDefaults = .standard) -> Bool {
        if let id = steamID {
            if id == 990080 { return true }
            guard let date = defaults.object(forKey: "dx12.minimum.\(id)") as? Date else { return false }
            return Date().timeIntervalSince(date) < 30 * 86400
        }
        // Epic and standalone copies may have no Steam ID.
        let name = title.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["hogwartslegacy", "hogwartslegacydigitaldeluxeedition", "hogwartslegacydeluxeedition"].contains(name)
    }

    static var supported: Bool { GraphicsLayer.d3dMetal.available && Engine.available.contains(.sikarugir) }
    static var advice: String {
        supported ? localized("This game requires DirectX 12. Use Sikarugir with D3DMetal in Graphics.")
                  : localized("This game requires DirectX 12. D3DMetal is unavailable on this Mac.")
    }
}
