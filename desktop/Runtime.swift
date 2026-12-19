import CryptoKit
import Foundation

final class DownloadObserver: NSObject, URLSessionTaskDelegate {
    private let started: @Sendable (URLSessionTask) -> Void

    init(_ started: @escaping @Sendable (URLSessionTask) -> Void) {
        self.started = started
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        started(task)
    }
}

enum Engine: String, CaseIterable, Identifiable {
    case sikarugir = "Sikarugir"
    case stable = "Wine Stable"
    case wineDXVK = "Wine 11 + DXVK"
    case alloy = "Alloy"
    var id: String { rawValue }

    static func choices(on version: OperatingSystemVersion, appleSilicon: Bool) -> [Engine] {
        if appleSilicon && version.majorVersion >= 28 { return [] }
        if version.majorVersion < 14 || (version.majorVersion == 14 && version.minorVersion < 6) {
            return [.stable]
        }
        return appleSilicon && (version.majorVersion, version.minorVersion) >= (26, 2)
            ? [.sikarugir, .stable, .alloy] : [.sikarugir, .stable]
    }

    static var available: [Engine] {
        #if arch(arm64)
        let appleSilicon = true
        #else
        let appleSilicon = false
        #endif
        return choices(on: ProcessInfo.processInfo.operatingSystemVersion, appleSilicon: appleSilicon)
    }

    static func options(for space: String?, engines: [Engine] = available) -> [Engine] {
        let engines = engines.filter { $0 != .alloy || Alloy.permitted(space) }
        guard space == Launcher.epic.rawValue else { return engines }
        return engines.map { $0 == .stable ? .wineDXVK : $0 }
    }

    private var version: String {
        switch self {
        case .alloy: return Alloy.current.folder
        case .stable: return "11.0_1"
        case .sikarugir: return "sikarugir-10.0_8"
        case .wineDXVK: return "wine-11.0_1-dxvk-1.10.3-r1"
        }
    }
    private var archive: URL {
        switch self {
        case .alloy: return Alloy.current.url
        case .stable, .wineDXVK: return URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.0_1/wine-stable-11.0_1-macos-x64.tar.xz")!
        case .sikarugir: return URL(string: "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineSikarugir10.0_8.tar.xz")!
        }
    }
    private var checksum: String {
        if self == .alloy { return Alloy.current.sha256 }
        return self != .sikarugir ? "b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388"
            : "2a6bcf2a3bf13cddf825599b6bc1e3659cbf71e1282c6d77141a92f6ac8d4c68"
    }
    static let root = URL.applicationSupportDirectory
        .appending(path: "Vintide/Runtimes", directoryHint: .isDirectory)
    private var executable: String {
        switch self {
        case .stable: return "Wine Stable.app/Contents/Resources/wine/bin/wine"
        case .wineDXVK, .alloy: return "wine/bin/wine"
        case .sikarugir: return "wswine.bundle/bin/wine"
        }
    }
    var path: String { Self.root.appending(path: version).appending(path: executable).path }
    var installed: Bool { FileManager.default.isExecutableFile(atPath: path) }
    var size: String {
        if self == .alloy { return Alloy.current.size }
        if self == .wineDXVK { return Engine.stable.installed ? "3 MB" : "188 MB" }
        return self == .stable ? "185 MB" : "260 MB"
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func libraries(in directory: URL, wineRoot: URL? = nil) -> String {
        let frameworks = directory.appending(path: "Template-1.0.30.app/Contents/Frameworks")
        return [frameworks.path, frameworks.appending(path: "GStreamer.framework/Libraries").path,
                (wineRoot ?? directory).appending(path: "wswine.bundle/lib/wine/x86_64-unix").path].joined(separator: ":")
    }

    var directory: URL { Self.root.appending(path: version) }

    // Sikarugir 10.0_8: movabs 'auou'/'def ', store the descriptor,
    // then set manufacturer 'appl'. Each FourCC is little-endian on disk.
    // The MIDI synth uses the same immediate but a different store.
    static func halAudioDriver(_ original: Data) -> Data? {
        let instruction = Data([0x48, 0xb8]) + Data("uoua fed".utf8)
            + Data([0x48, 0x89, 0x45, 0xd0, 0xc7, 0x45, 0xd8]) + Data("lppa".utf8)
        guard let match = original.range(of: instruction),
              original.range(of: instruction, in: match.upperBound..<original.endIndex) == nil
        else { return nil }
        var result = original
        let subtype = match.lowerBound + 6
        result.replaceSubrange(subtype..<(subtype + 4), with: "laha".utf8)
        return result
    }

    static func patchWineCoreAudio(in binary: URL) {
        let files = FileManager.default
        guard files.fileExists(atPath: binary.path) else { return }
        do {
            guard let patched = halAudioDriver(try Data(contentsOf: binary)) else { return }
            // Never replace the working driver if signing or verification fails.
            let stage = binary.deletingLastPathComponent()
                .appending(path: ".winecoreaudio-\(UUID().uuidString).so")
            try files.copyItem(at: binary, to: stage)
            defer { try? files.removeItem(at: stage) }
            try patched.write(to: stage)
            for args in [["--force", "--sign", "-"], ["--verify", "--strict"]] {
                let sign = Process()
                sign.executableURL = URL(filePath: "/usr/bin/codesign")
                sign.arguments = args + [stage.path]
                try sign.run()
                sign.waitUntilExit()
                guard sign.terminationStatus == 0 else {
                    NSLog("Vintide: audio driver signing failed for %@", binary.path)
                    return
                }
            }
            _ = try files.replaceItemAt(binary, withItemAt: stage)
        } catch {
            NSLog("Vintide: cannot update audio driver: %@", error.localizedDescription)
        }
    }

    typealias Report = @Sendable (String, URLSessionTask?) -> Void

    func install(report: @escaping Report) async throws -> String {
        let files = FileManager.default
        guard Self.available.contains(self == .wineDXVK ? .stable : self) else { throw Failure(localized("This engine needs a different macOS version.")) }
        if self == .alloy { return try await Alloy.current.install(report: report) }
        if installed {
            try checkWine(in: directory)
            return path
        }
        // Stage on the destination volume so an interrupted extraction is never selected.
        let stage = Self.root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: stage) }
        if self == .wineDXVK {
            let base = try await Engine.stable.install(report: report)
            let archive = try await GraphicsStore.dxvkPackage.download(into: stage, report: report)
            try Task.checkCancellation()
            try Self.buildDXVK(base: URL(filePath: base), archive: archive, stage: stage)
            try files.removeItem(at: archive)
        } else {
            try await unpack(archive, digest: checksum, into: stage, report: report)
        }
        if self == .sikarugir {
            let template = URL(string: "https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.30.tar.xz")!
            try await unpack(template, digest: "addfb59e7eebf19a8a5cd119f968c73c6ab81ef0b3f6b47d4ebc74383e920eca",
                             into: stage, report: report, member: "Template-1.0.30.app/Contents/Frameworks")
        }
        try Task.checkCancellation()
        report(localized("Starting %@…", rawValue), nil)
        try checkWine(in: stage)
        try files.moveItem(at: stage, to: directory)
        return path
    }

    // Use Wine 11's own Vulkan driver and MoltenVK. Only replace the two
    // 64-bit builtins in a private copy, never the installed base or prefix.
    static func buildDXVK(base: URL, archive: URL, stage: URL) throws {
        try GraphicsStore.dxvkPackage.verify(archive)
        let files = FileManager.default
        let copy = stage.appending(path: "wine")
        try files.copyItem(at: base.deletingLastPathComponent().deletingLastPathComponent(), to: copy)
        let destination = copy.appending(path: "lib/wine/x86_64-windows")
        let modules = ["d3d10core.dll", "d3d11.dll"]
        for name in modules { try files.removeItem(at: destination.appending(component: name)) }
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", archive.path, "-C", destination.path, "--strip-components=2"] +
            modules.map { GraphicsStore.dxvkArchive + "/x86_64-windows/" + $0 }
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0, modules.allSatisfy({ files.fileExists(atPath: destination.appending(component: $0).path) })
        else { throw SetupError(localized("Couldn’t prepare Wine 11 graphics. Try again.")) }
    }

    func unpack(_ archive: URL, digest: String, into stage: URL, report: @escaping Report, member: String? = nil, local: URL? = nil) async throws {
        let files = FileManager.default
        let part = member != nil ? localized("support files (2 of 2)") : (self == .sikarugir ? localized("Sikarugir (1 of 2)") : rawValue)
        let label = localized("Downloading %@", part)
        report(label, nil)
        let delegate = DownloadObserver { task in report(label, task) }
        let file: URL
        if let local { file = local }
        else {
            let (temp, response) = try await URLSession.shared.download(from: archive, delegate: delegate)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
                try? files.removeItem(at: temp)
                throw Failure(localized("%@ is unavailable. Try again or choose another engine.", rawValue))
            }
            file = temp
        }
        defer { if local == nil { try? files.removeItem(at: file) } }
        report(localized("Verifying %@…", part), nil)
        try verify(file, digest: digest)
        try Task.checkCancellation()
        report(localized("Unpacking %@…", part), nil)

        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", file.path, "-C", stage.path] + [member].compactMap { $0 }
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else {
            throw Failure(localized("Could not unpack Wine. Check available storage and retry."))
        }
    }

    private func verify(_ file: URL, digest: String) throws {
        var hash = SHA256()
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        while let block = try input.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
            throw Failure(localized("The download did not match the expected file. Please try again."))
        }
    }

    func checkWine(in folder: URL) throws {
        if self == .sikarugir {
            Self.patchWineCoreAudio(in: folder.appending(path:
                "wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so"))
        }
        let binary = folder.appending(path: executable)
        try probe(binary, in: folder)
        try probe(binary.deletingLastPathComponent().appending(path: "wineserver"), in: folder)
    }

    private func probe(_ binary: URL, in folder: URL) throws {
        try checkLaunch(component: binary.lastPathComponent, translation: Self.canRunIntel) {
            let wine = Process()
            wine.executableURL = binary
            if self == .sikarugir {
                var env = ProcessInfo.processInfo.environment
                env["DYLD_LIBRARY_PATH"] = Self.libraries(in: folder)
                wine.environment = env
            }
            wine.arguments = ["--version"]
            try wine.run()
            wine.waitUntilExit()
            return wine.terminationStatus == 0
        }
    }

    static func architectureError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(EBADARCH) { return true }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSExecutableArchitectureMismatchError { return true }
        guard let cause = ns.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
        return cause.domain == NSPOSIXErrorDomain && cause.code == Int(EBADARCH)
    }

    // An installation receipt alone cannot tell us whether translation works.
    static func canRunIntel() -> Bool? {
        #if arch(arm64)
        let test = Process()
        test.executableURL = URL(filePath: "/usr/bin/arch")
        test.arguments = ["-x86_64", "/usr/bin/true"]
        do { try test.run() } catch { return nil }
        test.waitUntilExit()
        return test.terminationStatus == 0
        #else
        return nil
        #endif
    }

    func checkLaunch(component: String, translation: () -> Bool?, launch: () throws -> Bool) throws {
        do {
            if try launch() { return }
        } catch {
            if Self.architectureError(error), let works = translation() {
                guard works else {
                    throw Failure(localized("This Mac couldn’t run an Intel test program. Install Rosetta if prompted. If it’s already installed, restart your Mac and try again."))
                }
                // Translation may have become available since the first attempt.
                if (try? launch()) == true { return }
                throw Failure(localized("Rosetta works, but %@ couldn’t start (%@). Try another engine.", rawValue, component))
            }
            throw Failure(localized("%@ could not start. Try another engine.", rawValue) + " (\(component)) " + error.localizedDescription)
        }
        throw Failure(localized("%@ could not start. Try another engine.", rawValue))
    }
}

// Dedicated ARM64 prefix. An x64 Wine prefix cannot safely be upgraded in place.
enum GenshinARM {
    static var supported: Bool {
        #if arch(arm64)
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 26, minorVersion: 4, patchVersion: 0))
        #else
        return false
        #endif
    }
    static let title = "Wine ARM64 11.22 · DXMT"
    static let directory = URL.applicationSupportDirectory.appending(path: "Vintide/Runtimes/genshin-arm64-11.22-dxmt-654f547")
    static let binary = directory.appending(path: "wine/bin/wine")
    static let runtime = Package(file: "runtime.tar.xz",
        source: URL(string: "https://github.com/yaagl/anime-game-wine/releases/download/wine-11-22-alpha1/wine-11.22-alpha-1-arm64.tar.xz")!,
        digest: "45480533a1b4bb7cbf6d1dc2ae05dee4546b2e655dd064b661621c3efd506ba1")
    static let revision = "654f547ffab4e0c395ee368aad52bb4586b04576"
    static let graphics = Package(file: "dxmt.zip",
        source: URL(string: "https://github.com/yaagl/anime-game-wine/releases/download/dxmt-654f547/dxmt-\(revision).zip")!,
        digest: "fbc0721fb72ebafd2bad0dbdd3d13a52056fd10c4a9a699cee2689363823255b")
    static let modules = ["dxgi.dll", "d3d11.dll", "d3d10core.dll", "winemetal.dll"]
    static func ready(in root: URL = directory) -> Bool {
        let files = FileManager.default
        return ["wine/bin/wine", "wine/bin/wineserver"].allSatisfy {
            files.isExecutableFile(atPath: root.appending(path: $0).path)
        } && modules.allSatisfy {
            files.isReadableFile(atPath: root.appending(path: "wine/lib/wine/aarch64-windows/" + $0).path)
        } && files.isReadableFile(atPath: root.appending(path: "wine/lib/wine/aarch64-unix/winemetal.so").path)
    }

    static func install(progress: (String) async -> Void) async throws {
        guard supported else { throw SetupError(localized("This engine needs a different macOS version.")) }
        if ready() { return }
        let work = directory.deletingLastPathComponent().appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        for (package, label) in [(runtime, "Wine ARM64"), (graphics, "DXMT")] {
            await progress(localized("Downloading %@…", label))
            _ = try await package.download(into: work)
        }
        await progress(localized("Unpacking %@…", title))
        try assemble(work: work, destination: directory)
    }

    static func assemble(work: URL, destination: URL) throws {
        let files = FileManager.default
        let stage = work.appending(component: "stage")
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        func expand(_ file: URL, to folder: URL) throws {
            try Task.checkCancellation()
            let task = Process()
            task.executableURL = URL(filePath: "/usr/bin/tar")
            task.arguments = ["-xf", file.path, "-C", folder.path]
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                throw SetupError(localized("Could not unpack Wine. Check available storage and retry."))
            }
        }
        let wine = work.appending(component: runtime.file)
        let dxmt = work.appending(component: graphics.file)
        try runtime.verify(wine)
        try graphics.verify(dxmt)
        try expand(wine, to: stage)
        try expand(dxmt, to: work)
        try expand(work.appending(component: "dxmt-\(revision).tar.gz"), to: work)
        for name in modules + ["winemetal.so"] {
            let relative = (name.hasSuffix(".so") ? "aarch64-unix/" : "aarch64-windows/") + name
            let target = stage.appending(path: "wine/lib/wine/" + relative)
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            try files.copyItem(at: work.appending(path: revision + "/" + relative), to: target)
        }
        guard ready(in: stage) else { throw SetupError(localized("Couldn’t prepare Wine 11 graphics. Try again.")) }
        try Task.checkCancellation()
        try files.moveItem(at: stage, to: destination)
    }

    static func home(for name: String, under root: URL = SpaceStorage.root) throws -> URL {
        let space = try SpaceStorage.checkedSpace(name, under: root)
        let home = space.appending(component: ".vintide-arm64")
        let files = FileManager.default
        guard (try? files.attributesOfItem(atPath: space.appending(component: ".vintide-genshin").path)[.type] as? FileAttributeType) == .typeRegular,
              (try? files.destinationOfSymbolicLink(atPath: home.path)) == nil,
              !files.fileExists(atPath: home.path) || (try? files.attributesOfItem(atPath: home.path)[.type] as? FileAttributeType) == .typeDirectory
        else { throw SetupError(localized("This folder isn’t a Vintide space.")) }
        return home
    }
}
