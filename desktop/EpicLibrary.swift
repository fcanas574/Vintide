import Foundation

struct EpicLibrary: Sendable, Identifiable {
    var id: URL { prefix }
    struct Game: Decodable, Identifiable, Sendable {
        struct Metadata: Decodable, Sendable {
            struct Artwork: Decodable, Sendable {
                let type, url: String?
            }
            let keyImages: [Artwork]?
            let namespace: String?
        }

        let app_name, app_title: String
        let metadata: Metadata?
        var cover: URL? {
            guard let images = metadata?.keyImages else { return nil }
            for type in ["DieselGameBoxTall", "OfferImageTall", "Thumbnail", "DieselGameBox", "OfferImageWide"] {
                for image in images where image.type == type {
                    guard let raw = image.url, var url = URLComponents(string: raw),
                          url.scheme == "https", let host = url.host?.lowercased(),
                          ["cdn1.epicgames.com", "cdn2.epicgames.com", "cdn.unrealengine.com"].contains(host),
                          url.user == nil, url.password == nil, url.port == nil else { continue }
                    url.queryItems = [URLQueryItem(name: "h", value: "480"), URLQueryItem(name: "resize", value: "1")]
                    if let result = url.url { return result }
                }
            }
            return nil
        }
        var id: String { app_name }
        var title: String { app_title }
    }

    struct Installed: Decodable {
        let app_name, title, install_path, executable: String
        let platform: String?
        let is_dlc: Bool?
    }

    static let space = Launcher.epic.rawValue
    private static let home = URL.applicationSupportDirectory.appending(path: "Vintide/Epic")
    static let package: Package = {
        #if arch(arm64)
        let arch = "arm64"
        let digest = "fce325ca0c6c7edd7aaed559ed3f09772689f7f259965ca9ba5fb90f4b5108eb"
        #else
        let arch = "x86_64"
        let digest = "c1515b989ce1c844cb3254c39562bb2d5cdac9e694ba2209f5a9a92f4a8f6b76"
        #endif
        return Package(file: "legendary-0.20.43-" + arch,
            source: URL(string: "https://github.com/Heroic-Games-Launcher/legendary/releases/download/0.20.43/legendary_macOS_" + arch)!,
            digest: digest)
    }()
    let prefix, games, profile: URL

    static let genshinTitle = "Genshin Impact"
    static let genshin = Game(app_name: genshinID, app_title: genshinTitle, metadata: nil)
    let standalone: Bool
    var spaceName: String { prefix.lastPathComponent }
    var hasDirectDownload: Bool { state == "partial" || state == "ready" }
    private let publisherTool: URL?
    private let helper: @Sendable () async throws -> URL

    init(root: URL = SpaceStorage.root, home: URL = EpicLibrary.home,
         standaloneSpace: String? = nil,
         publisherTool: URL? = Bundle.main.url(forResource: "vintide-sophon", withExtension: nil),
         helper: @escaping @Sendable () async throws -> URL = { try await EpicLibrary.prepare() }) throws {
        self.publisherTool = publisherTool
        self.helper = helper
        standalone = standaloneSpace != nil
        prefix = try SpaceStorage.checkedSpace(standaloneSpace ?? Self.space, under: root).resolvingSymlinksInPath()
        games = prefix.appending(path: "drive_c/Vintide Games")
        // Isolate sign-in and install records from Wine, other clients and recreated spaces.
        let attrs = try FileManager.default.attributesOfItem(atPath: prefix.path)
        guard let node = attrs[.systemFileNumber] as? NSNumber else { throw SetupError(localized("Cannot identify this space.")) }
        profile = standalone ? prefix : home.appending(component: "Library-" + node.stringValue)
    }

    // Epic distributes HoYoPlay rather than the game. Keep the publisher
    // download under the same managed folder without changing Epic's records.
    static let genshinID = "41869934302e4b8cafac2d3c0e7c293d"
    private var directState: URL { profile.appending(component: "genshin.state") }
    private var state: String? { try? String(contentsOf: directState, encoding: .utf8) }
    private func directFolder() throws -> URL {
        let root = try folder(Self.genshinID).appending(component: "Vintide Genshin")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: root.path),
           attrs[.type] as? FileAttributeType != .typeDirectory || state == nil {
            throw SetupError(localized("This game folder contains a link or a conflicting file."))
        }
        return root
    }

    private var directGame: LibraryApp? {
        guard state == "ready", let root = try? directFolder() else { return nil }
        let file = root.appending(component: "GenshinImpact.exe")
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              file.resolvingSymlinksInPath().path == file.path else { return nil }
        return LibraryApp(title: "Genshin Impact", icon: file, file: file, launcher: .epic, epicID: Self.genshinID)
    }

    func verifyGenshin(progress: @escaping @Sendable (Transfer) async -> Void) async throws -> Int {
        guard state == "ready" else { throw SetupError(localized("Choose Update to check and repair the game files.")) }
        try await SpaceEngine.requireIdle(spaceName, under: prefix.deletingLastPathComponent())
        let dir = try directFolder()
        let output = try await run(["verify", dir.path, "--json"], publisher: true, progress: progress)
        guard let count = try? JSONDecoder().decode(Int.self, from: output), count >= 0 else {
            throw SetupError(localized("Couldn’t verify game files. Check your connection and try again."))
        }
        return count
    }

    func checkGenshin(_ file: URL) async throws {
        guard directGame?.file == file else {
            throw SetupError(localized("Choose Update to check and repair the game files."))
        }
        do {
            _ = try await run(["check-startup", file.deletingLastPathComponent().path], publisher: true)
        } catch {
            throw SetupError(localized("Choose Update to check and repair the game files."))
        }
    }

    var pendingSetup: URL { prefix.appending(component: ".vintide-epic-pending") }
    var needsSetup: Bool { FileManager.default.fileExists(atPath: pendingSetup.path) }

    func canResume(_ id: String) -> Bool {
        guard Self.valid(id) else { return false }
        if id == Self.genshinID, let state { return state == "partial" }
        let file = profile.appending(path: "tmp").appending(component: id + ".resume")
        return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    var connected: Bool { !standalone && FileManager.default.fileExists(atPath: profile.appending(path: "user.json").path) }

    static func valid(_ id: String) -> Bool {
        id.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9._-]{0,159}\z"#, options: .regularExpression) != nil
    }

    func folder(_ id: String) throws -> URL {
        guard Self.valid(id) else { throw SetupError(localized("This Epic game has an unsupported identifier.")) }
        if standalone && id != Self.genshinID { throw SetupError(localized("This Epic game has an unsupported identifier.")) }
        let path = games.appending(component: standalone ? Self.genshinTitle : id)
        for url in [games, path] {
            if let info = try? FileManager.default.attributesOfItem(atPath: url.path),
               info[.type] as? FileAttributeType != .typeDirectory {
                throw SetupError(localized("This game folder contains a link or a conflicting file."))
            }
        }
        return path
    }

    private func records() throws -> [String: Installed] {
        if standalone { return [:] }
        let path = profile.appending(path: "installed.json")
        guard FileManager.default.fileExists(atPath: path.path) else { return [:] }
        return try JSONDecoder().decode([String: Installed].self, from: Data(contentsOf: path))
    }

    func installed() -> [LibraryApp] {
        guard let entries = try? records() else { return [] }
        var apps: [LibraryApp] = entries.compactMap { id, item in
            guard item.app_name == id, item.platform == "Windows", item.is_dlc != true,
                  let base = try? folder(id), item.install_path == base.path else { return nil }
            let relative = item.executable.replacingOccurrences(of: "\\", with: "/")
            let file = base.appending(path: relative).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(base.path + "/"), file.pathExtension.lowercased() == "exe",
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return LibraryApp(title: item.title, icon: file, file: file, launcher: .epic, epicID: id)
        }
        if let game = directGame {
            apps.removeAll { $0.epicID == Self.genshinID }
            apps.append(game)
        }
        return apps
    }

    static func prepare() async throws -> URL {
        let fm = FileManager.default
        let binary = home.appending(component: package.file)
        if !fm.fileExists(atPath: binary.path) {
            let stage = home.appending(component: UUID().uuidString)
            try fm.createDirectory(at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: stage) }
            let temp = try await package.download(into: stage)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
            try fm.moveItem(at: temp, to: binary)
        }
        try package.verify(binary)
        return binary
    }

    // Only Vintide-managed installations and interrupted downloads are removable.
    func uninstall(_ id: String, trash: (URL) throws -> URL? = { path in
        var destination: NSURL?
        try FileManager.default.trashItem(at: path, resultingItemURL: &destination)
        return destination as URL?
    }) async throws {
        let fm = FileManager.default
        let root = prefix.deletingLastPathComponent()
        let conflict = SetupError(localized("This game folder contains a link or a conflicting file."))
        guard try EpicLibrary(root: root, standaloneSpace: standalone ? spaceName : nil).profile.lastPathComponent == profile.lastPathComponent else { throw conflict }
        try await SpaceEngine.requireIdle(spaceName, under: root)
        let path = try folder(id)
        let entries = try records()
        let record = entries[id]
        let direct = id == Self.genshinID && state != nil
        let partial = canResume(id) && !direct
        if let record {
            guard record.app_name == id, record.install_path == path.path,
                  record.platform == "Windows", record.is_dlc != true else { throw conflict }
        } else if !partial && !direct { throw conflict }
        guard !entries.contains(where: { key, item in
            key != id && item.is_dlc != true && item.install_path.caseInsensitiveCompare(path.path) == .orderedSame
        }) else { throw conflict }

        let marker = profile.appending(path: "tmp").appending(component: id + ".resume")
        let backup = profile.appending(component: UUID().uuidString)
        var trashed: URL?
        if partial { try fm.moveItem(at: marker, to: backup) }
        do {
            if fm.fileExists(atPath: path.path) {
                trashed = try trash(path)
            }
            if record != nil {
                // The helper can report success on lock contention. Verify its record too.
                _ = try await run(["-y", "uninstall", id, "--keep-files", "--skip-uninstaller"])
                guard try records()[id] == nil else { throw conflict }
            }
        } catch {
            if let trashed { try? fm.moveItem(at: trashed, to: path) }
            if partial { try? fm.moveItem(at: backup, to: marker) }
            throw error
        }
        if direct { try? fm.removeItem(at: directState) }
        if partial { try? fm.removeItem(at: backup) }
    }

    struct InstallSize: Decodable, Sendable {
        let disk_size: Int64
        let download_size: Int64?

        static func parse(_ data: Data) -> Self? {
            struct Info: Decodable { let manifest: InstallSize? }
            guard let size = try? JSONDecoder().decode(Info.self, from: data).manifest,
                  size.disk_size > 0, (size.download_size ?? 0) >= 0 else { return nil }
            return size
        }

        func needsSpace(available: Int64?, reusingFiles: Bool) -> Bool {
            // The manifest describes the full game, not an incremental patch.
            guard !reusingFiles, let available else { return false }
            return disk_size > available
        }
    }

    func installSize(_ game: Game) async throws -> InstallSize? {
        _ = try folder(game.id)
        if game.id == Self.genshinID {
            _ = try directFolder()
            return InstallSize.parse(try await run(["info", "--json"], publisher: true))
        }
        let data = try await run(["info", game.id, "--platform", "Windows", "--json"])
        return InstallSize.parse(data)
    }

    var availableBytes: Int64? {
        let drive = prefix.appending(path: "drive_c")
        return (try? drive.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    func installArguments(_ id: String) throws -> [String] {
        let path = try folder(id)
        // Updates reuse the recorded path even when --base-path is supplied.
        if let prior = try records()[id], prior.install_path != path.path || prior.app_name != id {
            throw SetupError(localized("This game folder contains a link or a conflicting file."))
        }
        return ["-y", "install", id, "--platform", "Windows", "--base-path", games.path,
                "--game-folder", path.lastPathComponent, "--skip-dlcs", "--skip-sdl", "--max-workers", "4"]
    }

    func install(_ game: Game, progress: @escaping @Sendable (Transfer) async -> Void) async throws {
        _ = try folder(game.id)
        try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
        if game.id == Self.genshinID {
            let dir = try directFolder()
            try await SpaceEngine.requireIdle(spaceName, under: prefix.deletingLastPathComponent())
            try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("partial".utf8).write(to: directState, options: .atomic)
            _ = try await run(["install", dir.path], publisher: true, progress: progress)
            guard (try? dir.appending(component: "GenshinImpact.exe").resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw SetupError(localized("Download stopped. Check free space and your connection, then choose Install again to resume."))
            }
            try Data("ready".utf8).write(to: directState, options: .atomic)
        } else {
            _ = try await run(installArguments(game.id), progress: progress)
        }
        guard installed().contains(where: { $0.epicID == game.id }) else {
            throw SetupError(localized("Epic didn’t provide a playable Windows install. Check whether this game requires another publisher’s launcher."))
        }
    }

    func list() async throws -> [Game] {
        let output = try await run(["list", "--platform", "Windows", "--json"])
        return try JSONDecoder().decode([Game].self, from: output).filter {
            Self.valid($0.id) && ($0.id != Self.genshinID || hasDirectDownload)
        }
    }

    func signIn(_ value: String) async throws {
        guard let code = Self.code(value) else { throw SetupError(localized("Paste the authorizationCode from Epic’s sign-in page.")) }
        _ = try await run(["auth", "--disable-webview"], input: code)
        guard connected else { throw SetupError(localized("Epic couldn’t sign in. Request a fresh code and try again.")) }
    }

    static func code(_ input: String) -> String? {
        let json = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any]
        let code = (json?["authorizationCode"] as? String ?? input).trimmingCharacters(in: .whitespacesAndNewlines)
        return code.range(of: #"\A[A-Za-z0-9_-]{16,256}\z"#, options: .regularExpression) == nil ? nil : code
    }

    func disconnect() async throws {
        _ = try await run(["auth", "--delete"])
    }

    func launch(_ app: LibraryApp, wine: String) async throws {
        guard let id = app.epicID, installed().contains(where: { $0.epicID == id && $0.file == app.file })
        else { throw SetupError(localized("Open your Epic library and install this game again.")) }
        var env = [String: String]()
        if wine == Engine.sikarugir.path {
            try GraphicsStore.configure(&env, args: ["run", Self.space, app.file.path])
            env["DYLD_LIBRARY_PATH"] = env["VINTIDE_ENGINE_LIBS"]
        }
        let binary = env["VINTIDE_WINE"] ?? (wine.isEmpty ? "wine" : wine)
        _ = try await run(["launch", id, "--wine", binary, "--wine-prefix", prefix.path], extra: env)
    }

    struct Transfer: Sendable, Equatable {
        var percent: Double?
        var downloadedMiB: Double?
        var totalMiB: Double?
        var speedMiB: Double?

        // The helper also prints compression percentages, disk writes and
        // decompressed throughput. Only count bytes transferred over the network.
        mutating func read(_ line: String) {
            if let match = line.firstMatch(of: #/\bProgress:\s*([0-9]+(?:\.[0-9]+)?)%/#),
               let value = Double(match.1), value <= 100 {
                percent = value
            } else if let match = line.firstMatch(of: #/\bDownload size:\s*([0-9]+(?:\.[0-9]+)?) MiB/#) {
                totalMiB = Double(match.1)
            } else if let match = line.firstMatch(of: #/\bDownloaded:\s*([0-9]+(?:\.[0-9]+)?) MiB/#) {
                downloadedMiB = Double(match.1)
            } else if let match = line.firstMatch(of: #/\bDownload\s*-\s*([0-9]+(?:\.[0-9]+)?) MiB/s/#) {
                speedMiB = Double(match.1)
            }
        }

        var details: String {
            func size(_ mib: Double) -> String {
                let mb = mib * 1.048576
                let (value, unit) = mb >= 1000 ? (mb / 1000, "GB") :
                    mb > 0 && mb < 1 ? (mb * 1000, "KB") : (mb, "MB")
                return value.formatted(.number.precision(.fractionLength(0...(unit == "GB" ? 2 : 1)))) + " " + unit
            }
            var parts = [String]()
            if let totalMiB {
                parts.append(size(downloadedMiB ?? 0) + " / " + size(totalMiB))
            } else if let downloadedMiB {
                parts.append(size(downloadedMiB))
            }
            if let speedMiB { parts.append(size(speedMiB) + "/s") }
            return parts.joined(separator: "  ·  ")
        }
    }

    private func run(_ args: [String], input: String? = nil, extra: [String: String] = [:],
                     publisher: Bool = false, progress: (@Sendable (Transfer) async -> Void)? = nil) async throws -> Data {
        let binary: URL
        if publisher {
            guard let tool = publisherTool else {
                throw SetupError(localized("Vintide is missing a required file. Please reinstall the app."))
            }
            binary = tool
        } else {
            guard !standalone else { throw URLError(.unsupportedURL) }
            binary = try await helper()
        }
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let process = Process()
        var env = ProcessInfo.processInfo.environment
        env["LEGENDARY_CONFIG_PATH"] = publisher ? nil : profile.path
        env["BROWSER"] = "/usr/bin/true"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env.merge(extra) { _, new in new }
        process.environment = env
        process.executableURL = binary
        process.arguments = args
        process.currentDirectoryURL = profile
        let stdout = Pipe(), stderr = Pipe(), stdin = Pipe()
        // Never pass sign-in codes on the command line or persist helper output.
        process.standardInput = stdin
        let captureOutput = args.last == "--json"
        process.standardOutput = captureOutput ? stdout : FileHandle.nullDevice
        process.standardError = progress == nil ? FileHandle.nullDevice : stderr
        try Task.checkCancellation()
        // Register before launch so even a very short-lived helper signals completion.
        let finished = AsyncStream<Void> { continuation in
            process.terminationHandler = { _ in continuation.finish() }
        }
        try process.run()
        // Only target an isolated group led by this specific download helper.
        // Workers may keep stderr open even after their parent exits.
        let pid = process.processIdentifier
        let downloadGroup = progress != nil && pid > 1 && getpgid(pid) == pid && pid != getpgrp()
        if let input { try stdin.fileHandleForWriting.write(contentsOf: Data((input + "\n").utf8)) }
        try stdin.fileHandleForWriting.close()
        let output = await withTaskCancellationHandler {
            await Task.detached {
                var result = Data()
                // Verification streams progress and returns a single count. Drain progress
                // before awaiting that final result so the helper cannot block on stderr.
                if let progress {
                    var buffer = ""
                    var transfer = Transfer()
                    while true {
                        let chunk = stderr.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        buffer += String(decoding: chunk, as: UTF8.self)
                        let previous = transfer
                        while let end = buffer.firstIndex(where: \.isNewline) {
                            transfer.read(String(buffer[..<end]))
                            buffer.removeSubrange(...end)
                        }
                        if transfer != previous { await progress(transfer) }
                    }
                }
                if captureOutput { result = stdout.fileHandleForReading.readDataToEndOfFile() }
                for await _ in finished {}
                return result
            }.value
        } onCancel: {
            if downloadGroup {
                // Allow the downloader to flush its resume record first. Some
                // workers ignore interrupts while waiting on a queue.
                guard killpg(pid, SIGINT) == 0 else { return }
                Task.detached {
                    for signal in [SIGTERM, SIGKILL] {
                        for _ in 0..<20 {
                            try await Task.sleep(for: .milliseconds(100))
                            guard killpg(pid, 0) == 0 else { return }
                        }
                        guard killpg(pid, signal) == 0 else { return }
                    }
                }
            } else if process.isRunning {
                process.interrupt()
            }
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            switch args.first {
            case "verify": throw SetupError(localized("Couldn’t verify game files. Check your connection and try again."))
            case "launch": throw SetupError(localized("Epic couldn’t start the game. Check for an update or reconnect your account in Epic Library."))
            case "-y", "install": throw SetupError(localized("Download stopped. Check free space and your connection, then choose Install again to resume."))
            default: throw SetupError(localized("Epic couldn’t connect. Check your internet connection or sign in again."))
            }
        }
        return output
    }
}
