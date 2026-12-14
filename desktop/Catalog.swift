import CryptoKit
import Foundation

struct Package {
    let file: String
    let source: URL
    let digest: String

    static func vc(_ arch: String, _ hash: String) -> Package {
        let file = "VC_redist.\(arch).exe"
        let host = "https://download.visualstudio.microsoft.com/download/pr/3d45ef10-4d79-4d96-ba6f-3b0615ee9602"
        return Package(file: file, source: URL(string: "\(host)/\(hash.uppercased())/\(file)")!, digest: hash)
    }

    func verify(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1048576), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
            throw SetupError(localized("The download didn’t match the expected file. Vintide stopped before opening it. Check for a Vintide update or use Open File with an installer you trust."), retryable: false)
        }
    }

    func download(into folder: URL, report: Engine.Report? = nil) async throws -> URL {
        let observer = DownloadObserver { task in report?(localized("Downloading graphics…"), task) }
        let (temp, response) = try await URLSession.shared.download(from: source, delegate: observer)
        report?(localized("Checking and preparing graphics…"), nil)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
            throw SetupError(localized("Could not download %@. Try again later.", file))
        }
        try verify(temp)
        let url = folder.appending(path: file)
        try FileManager.default.moveItem(at: temp, to: url)
        return url
    }
}

struct SetupError: LocalizedError {
    let errorDescription: String?
    let retryable: Bool
    init(_ text: String, retryable: Bool = true) { errorDescription = text; self.retryable = retryable }
}

struct CommandError: LocalizedError {
    // Only report a loader error and a bare DLL name. Wine output can include
    // usernames, full paths and launch arguments.
    var launchCode: String {
        var code = "?"
        let report = details.lowercased()
        let driverFailure = report.contains("initdriver failed") ||
            (report.contains("hoyokprotect.sys") && report.contains("wdfldr.sys") && report.contains("not found"))
        for raw in report.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.hasPrefix("exit status "), let status = Int32(line.dropFirst(12)) {
                code = String(status)
            }
            if line.contains("err:module:import_dll"), line.contains("not found"),
               let match = line.range(of: #"(?<=library )[a-z0-9_.+-]{1,80}\.dll(?= )"#, options: .regularExpression) {
                return code + " · " + String(line[match])
            }
        }
        if driverFailure { return code + " · " + localized("Game driver failed to load") }
        if report.contains("unhandled exception 0xc0000005") { return code + " · 0xC0000005" }
        return code
    }

    let details: String
    var errorDescription: String? { localized("The Windows command didn’t finish. Check your engine in the sidebar and try again.") }
}

struct InstallationIssue: Error, Identifiable {
    let id = UUID()
    let launcher: Launcher
    let title: String
    let message: String
    let details: String?
    let canRetry: Bool

    init(_ item: Launcher, _ title: String, _ message: String, error: Error? = nil, canRetry: Bool = true) {
        launcher = item
        self.title = title
        self.message = message
        self.canRetry = canRetry
        details = (error as? CommandError)?.details ?? error?.localizedDescription
    }
}

enum Launcher: String, CaseIterable, Identifiable {
    case steam = "Steam"
    // The on-disk name is permanent. Renaming it would orphan existing game paths.
    case epic = "Epic Games Launcher"
    var id: String { rawValue }
    var executable: String { self == .steam ? "steam.exe" : "epicgameslauncher.exe" }
    var title: String { self == .epic ? localized("Epic Games") : rawValue }
    static func spaceTitle(_ name: String) -> String { Launcher(rawValue: name)?.title ?? name }

    static let steamInstaller = Package(file: "SteamSetup.exe",
        source: URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!,
        digest: "7d3654531c32d941b8cae81c4137fc542172bfa9635f169cb392f245a0a12bcb")

    static let dependencies = [
        ("x86", Package.vc("x86", "0c09f2611660441084ce0df425c51c11e147e6447963c3690f97e0b25c55ed64")),
        ("x64", Package.vc("x64", "cc0ff0eb1dc3f5188ae6300faef32bf5beeba4bdd6e8e445a9184072096b713b"))
    ]

    static func runtimeReady(_ output: String) -> Bool {
        let fields = output.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
        guard fields.contains(["Installed", "REG_DWORD", "0x1"]),
              let version = fields.first(where: { $0.count == 3 && $0[0] == "Version" && $0[1] == "REG_SZ" }) else { return false }
        let parts = version[2].drop(while: { $0 == "v" }).split(separator: ".").compactMap { Int($0) }
        return parts.count >= 3 && !parts.lexicographicallyPrecedes([14, 44, 35211])
    }

    static func ensureRuntimes(in space: String, run: ([String]) async throws -> String,
                               download: (Package, String) async throws -> URL,
                               progress: (String) async -> Void,
                               missing: (String, Error?) throws -> Never) async throws {
        for (arch, dependency) in Self.dependencies {
            let key = #"HKLM\Software\Microsoft\VisualStudio\14.0\VC\Runtimes\"# + arch
            let probe = ["exec", space, "reg", "query", key, arch == "x86" ? "/reg:32" : "/reg:64"]
            func installed() async -> Bool {
                guard let output = try? await run(probe) else { return false }
                return Self.runtimeReady(output)
            }
            if await installed() { continue }
            let label = arch == "x86" ? "Visual C++ (32-bit)" : "Visual C++ (64-bit)"
            let file = try await download(dependency, label)
            await progress(localized("Opening %@ setup. This can take a minute…", label))
            var failure: Error?
            do { _ = try await run(["run", space, file.path, "/install", "/norestart"]) }
            catch { failure = error }
            await progress(localized("Checking %@…", label))
            guard await installed() else {
                try missing(label, failure)
            }
        }
    }

    static func prepareGenshin(in space: String, run: ([String]) async throws -> String,
                               progress: (String) async -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await ensureRuntimes(in: space, run: run, download: { package, label in
            await progress(localized("Downloading %@…", label))
            return try await package.download(into: folder)
        }, progress: progress) { label, _ in
            throw SetupError(localized("%@ is still needed", label) + "\n" +
                localized("Try again and finish the Microsoft installer before continuing to %@.", EpicLibrary.genshinTitle))
        }
    }

    func location(in paths: String) -> URL? {
        let matches = paths.split(separator: "\n").filter { $0.lowercased().hasSuffix("/" + executable) }
        // Epic's first update also installs a same-named Engine binary.
        if self == .epic, let portal = matches.first(where: {
            $0.lowercased().hasSuffix("/portal/binaries/win64/epicgameslauncher.exe")
        }) { return URL(filePath: String(portal)) }
        let preferred = self == .steam ? "/steam/steam.exe" : "/win64/epicgameslauncher.exe"
        let path = matches.first { $0.lowercased().hasSuffix(preferred) } ?? matches.first
        return path.map { URL(filePath: String($0)) }
    }

    func install(run: ([String]) async throws -> String,
                 fetch: (Package, URL) async throws -> URL = { try await $0.download(into: $1) },
                 prepareMetal: (() async throws -> Void)? = nil,
                 progress: (String) async -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        func download(_ package: Package, name: String) async throws -> URL {
            await progress(localized("Downloading %@…", name))
            do { return try await fetch(package, folder) }
            catch let error as SetupError {
                throw InstallationIssue(self, localized("Couldn’t download %@", name), error.localizedDescription,
                                        canRetry: error.retryable)
            } catch {
                throw InstallationIssue(self, localized("Couldn’t download %@", name),
                    localized("Check your connection and try again. Your space is saved."), error: error)
            }
        }
        let names = try await run(["list"]).split(separator: "\n")
        if !names.contains(Substring(rawValue)) {
            await progress(localized("Creating %@ space…", title))
            do { _ = try await run(["create", rawValue]) }
            catch {
                throw InstallationIssue(self, localized("Couldn’t create the %@ space", title),
                    localized("Check your engine in the sidebar and make sure there’s room on your Mac."), error: error)
            }
        }
        // Configure graphics once. Both stores need the game runtimes below.
        if self == .epic {
            if !names.contains(Substring(rawValue)), let prepareMetal {
                await progress(localized("Preparing graphics for %@…", title))
                try await prepareMetal()
            }
        }
        try await Self.ensureRuntimes(in: rawValue, run: run, download: download, progress: progress) { label, failure in
            throw InstallationIssue(self, localized("%@ is still needed", label),
                localized("Try again and finish the Microsoft installer before continuing to %@.", title), error: failure)
        }
        guard self == .steam else { return }
        let installer = try await download(Self.steamInstaller, name: rawValue)
        let previouslyInstalled = location(in: try await run(["apps", rawValue])) != nil
        if !previouslyInstalled, let prepareMetal {
            await progress(localized("Preparing graphics for %@…", rawValue))
            do { try await prepareMetal() }
            catch {
                throw InstallationIssue(self, localized("Couldn’t prepare graphics for %@", rawValue),
                    localized("Check your connection and try again. Your space and Microsoft setup are saved."), error: error)
            }
        }
        await progress(localized("Installing Steam in your space…"))
        var failure: Error?
        let command = ["run", rawValue, installer.path, "/S"]
        do { _ = try await run(command) }
        catch { failure = error }
        await progress(localized("Looking for %@…", rawValue))
        let found = location(in: try await run(["apps", rawValue])) != nil
        if previouslyInstalled && failure != nil && found {
            throw InstallationIssue(self, localized("Couldn’t confirm the reinstall"),
                localized("Your existing copy of %@ is still in this space. You can open it or try setup again.", rawValue), error: failure)
        }
        guard found else {
            throw InstallationIssue(self, localized("Steam setup didn’t finish"),
                localized("The installer closed without adding Steam. Your space is saved. Try again or check the selected engine in the sidebar."), error: failure)
        }
    }
}
