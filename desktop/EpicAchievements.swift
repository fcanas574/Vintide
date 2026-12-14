import Foundation

// Epic's store API is read-only here. Some games only have in-game achievements.
enum EpicAchievements {
    struct Badge: Decodable, Identifiable {
        let name: String
        let hidden: Bool?
        let lockedDisplayName, unlockedDisplayName, lockedDescription, unlockedDescription: String?
        let lockedIconLink, unlockedIconLink: String?
        let XP: Int?
        var id: String { name }

        func icon(unlocked: Bool) -> URL? {
            guard unlocked || hidden != true,
                  let raw = unlocked ? unlockedIconLink : lockedIconLink,
                  let url = URL(string: raw), url.scheme == "https",
                  url.host == "shared-static-prod.epicgames.com", url.user == nil,
                  url.password == nil, url.port == nil else { return nil }
            return url
        }
    }

    struct Unlock: Decodable {
        let achievementName: String
        let unlocked: Bool
    }

    private struct Response<Payload: Decodable>: Decodable {
        struct Issue: Decodable {}
        let data: Payload?
        let errors: [Issue]?
    }

    private struct Catalog: Decodable {
        struct Product: Decodable {
            struct Entry: Decodable { let achievement: Badge }
            let achievements: [Entry]?
        }
        struct Store: Decodable { let productAchievementsRecordBySandbox: Product }
        let Achievement: Store
    }

    private struct Player: Decodable {
        struct History: Decodable {
            struct Record: Decodable {
                struct Entry: Decodable { let playerAchievement: Unlock }
                let totalUnlocked: Int
                let playerAchievements: [Entry]?
            }
            let records: [Record]?
        }
        struct Store: Decodable { let playerAchievementGameRecordsBySandbox: History }
        let PlayerAchievement: Store
    }

    private static func decode<T: Decodable>(_ type: T.Type, from bytes: Data) throws -> T {
        let response = try JSONDecoder().decode(Response<T>.self, from: bytes)
        guard response.errors?.isEmpty != false, let data = response.data else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    static func badges(from data: Data) throws -> [Badge] {
        let result = try decode(Catalog.self, from: data).Achievement.productAchievementsRecordBySandbox
        return result.achievements?.map(\.achievement) ?? []
    }

    static func unlocks(from data: Data) throws -> [String: Unlock]? {
        let result = try decode(Player.self, from: data).PlayerAchievement.playerAchievementGameRecordsBySandbox
        guard let record = result.records?.first else { return nil }
        var earned = [String: Unlock]()
        for item in record.playerAchievements ?? [] where item.playerAchievement.unlocked {
            earned[item.playerAchievement.achievementName] = item.playerAchievement
        }
        guard earned.count == record.totalUnlocked else { throw URLError(.cannotParseResponse) }
        return earned
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func request(_ query: String, variables: [String: String], token: String? = nil) async throws -> Data {
        let params = try JSONEncoder().encode(variables)
        var url = URLComponents(string: "https://store.epicgames.com/graphql")!
        url.queryItems = [URLQueryItem(name: "query", value: query),
                          URLQueryItem(name: "variables", value: String(decoding: params, as: UTF8.self))]
        var request = URLRequest(url: url.url!, timeoutInterval: 15)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    static func catalog(_ namespace: String, locale: String) async throws -> [Badge] {
        let query = """
        query GameAchievements($sandboxId: String!, $locale: String!) { Achievement { productAchievementsRecordBySandbox(sandboxId: $sandboxId, locale: $locale) { totalAchievements achievements { achievement { name hidden unlockedDisplayName lockedDisplayName unlockedDescription lockedDescription unlockedIconLink lockedIconLink XP } } } } }
        """
        return try badges(from: await request(query, variables: ["sandboxId": namespace, "locale": locale]))
    }

    static func progress(_ namespace: String, library: EpicLibrary) async throws -> [String: Unlock]? {
        // Only read the current Epic Library session after the player requests progress.
        struct Session: Decodable { let account_id, access_token: String }
        let file = library.profile.appending(component: "user.json")
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw URLError(.userAuthenticationRequired)
        }
        let session = try JSONDecoder().decode(Session.self, from: Data(contentsOf: file))
        let query = """
        query Player($sandboxId: String!, $epicAccountId: String!) { PlayerAchievement { playerAchievementGameRecordsBySandbox(epicAccountId: $epicAccountId, sandboxId: $sandboxId) { records { totalUnlocked playerAchievements { playerAchievement { achievementName unlocked } } } } } }
        """
        let bytes = try await request(query, variables: ["sandboxId": namespace, "epicAccountId": session.account_id],
                                      token: session.access_token)
        return try unlocks(from: bytes)
    }
}
