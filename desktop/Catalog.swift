import CryptoKit
import Darwin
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

// Wine services inherit stderr from the first registry probe and can keep
// writing there after that probe exits. Use one anonymous file per launch.
struct WineServiceLog {
    let writer: FileHandle
    private let reader: FileHandle

    init() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        writer = try FileHandle(forWritingTo: url)
        reader = try FileHandle(forReadingFrom: url)
    }

    func markLaunch() -> UInt64 { (try? reader.seekToEnd()) ?? 0 }

    func messages(since start: UInt64) -> String {
        do {
            let end = try reader.seekToEnd()
            guard end > start else { return "" }
            let limit: UInt64 = 65536
            try reader.seek(toOffset: start)
            var data = try reader.read(upToCount: Int(min(end - start, limit))) ?? Data()
            if end - start > limit {
                let tail = max(start + limit, end - limit)
                if tail > start + limit { data.append(10) }
                try reader.seek(toOffset: tail)
                data.append(try reader.read(upToCount: Int(end - tail)) ?? Data())
            }
            return String(decoding: data, as: UTF8.self)
        } catch { return "" }
    }
}

enum GenshinCompatibility {
    // Unknown layouts stay experimental. Finding the loader alone cannot prove compatibility.
    static func missingLoader(wine: String) -> Bool {
        guard wine.hasPrefix("/") else { return false }
        let modules = URL(filePath: wine).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "lib/wine/x86_64-windows")
        let files = FileManager.default
        return files.isReadableFile(atPath: modules.appending(path: "ntoskrnl.exe").path)
            && !files.isReadableFile(atPath: modules.appending(path: "wdfldr.sys").path)
    }
}

// Only consider driver messages produced during this launch. The log may
// persist across updates, be truncated, or not exist until the first failure.
struct GenshinDriverLog {
    private let file: URL
    private let previous: (inode: UInt64, size: UInt64, modified: Date)?

    init(executable: URL) {
        let log = executable.deletingLastPathComponent().appending(path: "driverError.log")
        file = log
        previous = Self.metadata(log)
    }

    private static func metadata(_ url: URL) -> (inode: UInt64, size: UInt64, modified: Date)? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let inode = info[.systemFileNumber] as? UInt64, let size = info[.size] as? UInt64,
              let modified = info[.modificationDate] as? Date else { return nil }
        return (inode, size, modified)
    }

    func failure() -> String? {
        guard let current = Self.metadata(file), current.size > 0 else { return nil }
        var offset: UInt64 = 0
        if let previous, previous.inode == current.inode {
            if previous.size == current.size && previous.modified == current.modified { return nil }
            if previous.size < current.size { offset = previous.size }
        }
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_ino == current.inode,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return nil }
        if current.size > 8192 { offset = max(offset, current.size - 8192) }
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: 8192) ?? Data()
            let text = String(decoding: data.filter { $0 != 0 }, as: UTF8.self)
            return CommandError.driverSignal(text)
        } catch { return nil }
    }
}

enum GenshinNetwork {
    // Resolve the global dispatch host while Wine prepares the space. Wine
    // uses the system resolver too. Never wait on DNS or override its answer.
    static func prepareDispatch() {
        DispatchQueue.global(qos: .userInitiated).async {
            var addresses: UnsafeMutablePointer<addrinfo>?
            if getaddrinfo("dispatchosglobal.yuanshen.com", "443", nil, &addresses) == 0,
               let addresses { freeaddrinfo(addresses) }
        }
    }

    // A local redirect is a troubleshooting clue, not proof that a required
    // endpoint is unreachable. Never modify the hosts file or retain its entries.
    static func hasLocalRedirect(_ hosts: String) -> Bool {
        let domains = ["hoyoverse.com", "mihoyo.com", "yuanshen.com"]
        for line in hosts.split(whereSeparator: \.isNewline) {
            let fields = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            guard let address = fields.first,
                  ["0.0.0.0", "127.0.0.1", "::", "::1"].contains(String(address)) else { continue }
            for alias in fields.dropFirst() {
                let host = alias.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
            }
        }
        return false
    }

    static func checkHosts() async -> Bool {
        await Task.detached(priority: .utility) {
            guard let file = FileHandle(forReadingAtPath: "/etc/hosts") else { return false }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: 4 * 1024 * 1024) else { return false }
            return hasLocalRedirect(String(decoding: data, as: UTF8.self))
        }.value
    }
}

struct CommandError: LocalizedError {
    static func driverSignal(_ text: String) -> String? {
        let report = text.lowercased()
        for raw in report.split(whereSeparator: \.isNewline).reversed() {
            let line = String(raw)
            if line.contains("initdriver failed") {
                let range = line.range(of: #"\[\s*[0-9]{1,10}(?:\s*,\s*[0-9]{1,10}){1,3}\s*\]"#, options: .regularExpression)
                return range.map { String(line[$0]) } ?? ""
            }
        }
        if report.contains("zwloaddriver"), report.contains("hoyoprotect"), report.contains("c0000142") {
            return "0xC0000142"
        }
        return nil
    }

    var exitedWithFive: Bool { details.split(separator: "\n").first == "Exit status 5" }
    enum GenshinRecovery { case incompatibleDriver, verifyFiles }
    var genshinRecovery: GenshinRecovery? {
        if missingDriverLoader { return .incompatibleDriver }
        return exitedWithFive ? .verifyFiles : nil
    }
    var missingDriverLoader: Bool {
        details.lowercased().split(whereSeparator: \.isNewline).contains {
            $0.contains("hoyokprotect.sys") && $0.contains("wdfldr.sys") && $0.contains("not found")
        }
    }
    // Only report a loader error and a bare DLL name. Wine output can include
    // usernames, full paths and launch arguments.
    var launchCode: String {
        let first = details.prefix { !$0.isNewline }
        let code = first.hasPrefix("Exit status ") ? Int32(first.dropFirst(12)).map { String($0) } ?? "?" : "?"
        let report = details.lowercased()
        var missing: String?
        for raw in report.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.contains("err:module:import_dll"), line.contains("not found"),
               let match = line.range(of: #"(?<=library )[a-z0-9_.+-]{1,80}\.dll(?= )"#, options: .regularExpression) {
                if missing == nil { missing = String(line[match]) }
            }
        }
        var signals = [code]
        if let signal = driverFailure ?? Self.driverSignal(details) {
            signals.append(localized("Game driver failed to load"))
            if !signal.isEmpty { signals.append(signal) }
        }
        if missingDriverLoader { signals.append("wdfldr.sys") }
        if let missing { signals.append(missing) }
        if report.contains("unhandled exception 0xc0000005") || report.contains("exception_access_violation")
            || report.contains("code=c0000005") { signals.append("0xC0000005") }
        return signals.joined(separator: " · ")
    }

    let details: String
    var driverFailure: String? = nil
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

    // Wine's default Windows 10 profile can fail during global client startup.
    // Match the profile across the dedicated space's helper processes. In the
    // legacy shared Epic space, scope the change to the game executable.
    static func prepareGenshinProfile(in space: String, standalone: Bool,
                                      run: ([String]) async throws -> String) async throws {
        let key = standalone ? #"HKCU\Software\Wine"# : #"HKCU\Software\Wine\AppDefaults\GenshinImpact.exe"#
        let reg = ["exec", space, "reg"]
        func ready() async throws -> Bool {
            let output = try await run(reg + ["query", key, "/v", "Version"])
            return output.lowercased().split(whereSeparator: \.isNewline).contains {
                $0.split(whereSeparator: \.isWhitespace) == ["version", "reg_sz", "win11"]
            }
        }
        if (try? await ready()) == true { return }
        try Task.checkCancellation()
        let failure = SetupError(localized("Couldn’t set up Windows 11 for Genshin Impact. Close apps in this space and try again."))
        do {
            _ = try await run(reg + ["add", key, "/v", "Version", "/t", "REG_SZ", "/d", "win11", "/f"])
            guard try await ready() else { throw failure }
        } catch {
            try Task.checkCancellation()
            throw failure
        }
    }

    static func prepareGenshin(in space: String, standalone: Bool, run: ([String]) async throws -> String,
                               progress: (String) async -> Void) async throws {
        try await prepareGenshinProfile(in: space, standalone: standalone, run: run)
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
