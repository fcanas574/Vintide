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
    var id: String { rawValue }

    static func choices(on version: OperatingSystemVersion, appleSilicon: Bool) -> [Engine] {
        if appleSilicon && version.majorVersion >= 28 { return [] }
        if version.majorVersion < 14 || (version.majorVersion == 14 && version.minorVersion < 6) {
            return [.stable]
        }
        return [.sikarugir, .stable]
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
        guard space == Launcher.epic.rawValue else { return engines }
        return engines.map { $0 == .stable ? .wineDXVK : $0 }
    }

    private var version: String {
        switch self {
        case .stable: return "11.0_1"
        case .sikarugir: return "sikarugir-10.0_8"
        case .wineDXVK: return "wine-11.0_1-dxvk-1.10.3-r1"
        }
    }
    private var archive: URL {
        switch self {
        case .stable, .wineDXVK: return URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.0_1/wine-stable-11.0_1-macos-x64.tar.xz")!
        case .sikarugir: return URL(string: "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineSikarugir10.0_8.tar.xz")!
        }
    }
    private var checksum: String {
        self != .sikarugir ? "b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388"
            : "2a6bcf2a3bf13cddf825599b6bc1e3659cbf71e1282c6d77141a92f6ac8d4c68"
    }
    private static let root = URL.applicationSupportDirectory
        .appending(path: "Vintide/Runtimes", directoryHint: .isDirectory)
    private var executable: String {
        switch self {
        case .stable: return "Wine Stable.app/Contents/Resources/wine/bin/wine"
        case .wineDXVK: return "wine/bin/wine"
        case .sikarugir: return "wswine.bundle/bin/wine"
        }
    }
    var path: String { Self.root.appending(path: version).appending(path: executable).path }
    var installed: Bool { FileManager.default.isExecutableFile(atPath: path) }
    var size: String {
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

    typealias Report = @Sendable (String, URLSessionTask?) -> Void

    func install(report: @escaping Report) async throws -> String {
        let files = FileManager.default
        guard Self.available.contains(self == .wineDXVK ? .stable : self) else { throw Failure(localized("This engine needs a different macOS version.")) }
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

    private func unpack(_ archive: URL, digest: String, into stage: URL, report: @escaping Report, member: String? = nil) async throws {
        let files = FileManager.default
        let part = member != nil ? localized("support files (2 of 2)") : (self == .sikarugir ? localized("Sikarugir (1 of 2)") : rawValue)
        let label = localized("Downloading %@", part)
        report(label, nil)
        let delegate = DownloadObserver { task in report(label, task) }
        let (file, response) = try await URLSession.shared.download(from: archive, delegate: delegate)
        defer { try? files.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure(localized("%@ is unavailable. Try again or choose another engine.", rawValue))
        }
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

    private func checkWine(in folder: URL) throws {
        let binary = folder.appending(path: executable)
        try probe(binary, in: folder)
        try probe(binary.deletingLastPathComponent().appending(path: "wineserver"), in: folder)
    }

    private func probe(_ binary: URL, in folder: URL) throws {
        let wine = Process()
        wine.executableURL = binary
        if self == .sikarugir {
            var env = ProcessInfo.processInfo.environment
            env["DYLD_LIBRARY_PATH"] = Self.libraries(in: folder)
            wine.environment = env
        }
        wine.arguments = ["--version"]
        do {
            try wine.run()
            wine.waitUntilExit()
            if wine.terminationStatus == 0 { return }
        } catch {
            throw Failure(localized("Wine requires Rosetta on Apple Silicon. %@", error.localizedDescription))
        }
        throw Failure(localized("%@ could not start. Try another engine.", rawValue))
    }
}
