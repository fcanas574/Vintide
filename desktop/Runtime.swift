import CryptoKit
import Foundation

enum ManagedWine {
    private static let version = "11.0_1"
    private static let archive = URL(string:
        "https://github.com/Gcenx/macOS_Wine_builds/releases/download/\(version)/wine-stable-\(version)-macos-x64.tar.xz")!
    private static let checksum = "b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388"
    private static let root = URL.applicationSupportDirectory
        .appending(path: "Vintide/Runtimes", directoryHint: .isDirectory)
    private static let executable = "Wine Stable.app/Contents/Resources/wine/bin/wine"
    static var path: String { root.appending(path: version).appending(path: executable).path }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func install() async throws -> String {
        let files = FileManager.default
        if files.isExecutableFile(atPath: path) {
            try checkWine(path)
            return path
        }
        let (file, response) = try await URLSession.shared.download(from: archive)
        defer { try? files.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("Wine Stable is unavailable. Retry the download or choose an existing Wine executable.")
        }
        try verify(file)

        // Stage on the destination volume so an interrupted extraction is never selected.
        let stage = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: stage) }
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", file.path, "-C", stage.path]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else {
            throw Failure("Could not unpack Wine. Check available storage and retry.")
        }
        try Task.checkCancellation()
        try checkWine(stage.appending(path: executable).path)
        try files.moveItem(at: stage, to: root.appending(path: version))
        return path
    }

    private static func verify(_ file: URL) throws {
        var hash = SHA256()
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        while let block = try input.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == checksum else {
            throw Failure("Wine failed the SHA-256 check. The download was discarded. Please retry.")
        }
    }

    private static func checkWine(_ binary: String) throws {
        let wine = Process()
        wine.executableURL = URL(filePath: binary)
        wine.arguments = ["--version"]
        do {
            try wine.run()
            wine.waitUntilExit()
            if wine.terminationStatus == 0 { return }
        } catch {
            throw Failure("Wine requires Rosetta on Apple Silicon. \(error.localizedDescription)")
        }
        throw Failure("Wine failed its startup check. Choose another Wine executable.")
    }
}
