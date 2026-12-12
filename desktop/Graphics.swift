import Foundation

enum MetalGraphics {
    static let engine = Engine.sikarugir
    static let directory = engine.directory.appending(path: "dxmt-0.81")
    static let executable = directory.appending(path: "wswine.bundle/bin/wine")
    private static let package = Package(file: "dxmt-v0.81.tar.gz",
        source: URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz")!,
        digest: "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3")
    private static let components = ["x86_64-unix/winemetal.so", "x86_64-windows/winemetal.dll",
        "x86_64-windows/d3d11.dll", "x86_64-windows/d3d10core.dll", "x86_64-windows/dxgi.dll"]

    static func enabled(_ name: String, under root: URL = SpaceStorage.root) -> Bool {
        guard let folder = try? SpaceStorage.checkedSpace(name, under: root) else { return false }
        return FileManager.default.fileExists(atPath: folder.appending(path: ".vintide-metal").path)
    }

    static func usesMetal(_ args: [String], under root: URL = SpaceStorage.root) -> Bool {
        args.count > 1 && ["run", "exec", "config"].contains(args[0]) && enabled(args[1], under: root)
    }

    static func configure(_ environment: inout [String: String], args: [String]) throws {
        let useMetal = usesMetal(args)
        if useMetal {
            guard FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw SetupError("Metal support is missing. Turn Metal off and back on in this space.")
            }
            environment["VINTIDE_WINE"] = executable.path
        }
        environment["VINTIDE_ENGINE_LIBS"] = Engine.libraries(in: engine.directory,
            wineRoot: useMetal ? directory : engine.directory)
    }

    static func set(_ active: Bool, for name: String) async throws {
        let folder = try SpaceStorage.checkedSpace(name)
        let marker = folder.appending(path: ".vintide-metal")
        if active {
            guard #available(macOS 15, *) else { throw SetupError("Metal graphics requires macOS 15 or later.") }
            try await prepare()
            try Data("0.81\n".utf8).write(to: marker, options: .atomic)
        } else {
            try FileManager.default.removeItem(at: marker)
        }
    }

    private static func prepare() async throws {
        let files = FileManager.default
        if files.isExecutableFile(atPath: executable.path) { return }
        let stage = engine.directory.appending(path: UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let archive = try await package.download(into: stage)
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", stage.path] + components.map { "v0.81/" + $0 }
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw SetupError("Couldn’t unpack the graphics download.") }

        // Keep the original engine and the Windows installation intact.
        let build = stage.appending(path: "build")
        try files.createDirectory(at: build, withIntermediateDirectories: false)
        let bundle = build.appending(path: "wswine.bundle")
        try files.copyItem(at: engine.directory.appending(path: "wswine.bundle"), to: bundle)
        for component in components {
            let target = bundle.appending(path: "lib/wine/" + component)
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            try files.moveItem(at: stage.appending(path: "v0.81/" + component), to: target)
        }
        try files.moveItem(at: build, to: directory)
    }
}
