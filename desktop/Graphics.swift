import Foundation

enum GraphicsLayer: String, CaseIterable, Identifiable {
    case standard = "WineD3D"
    case dxmt = "DXMT"
    case d3dMetal = "D3DMetal"
    case dxvk = "DXVK"
    var id: String { rawValue }
    var description: String {
        switch self {
        case .standard: return localized("Built into Wine. A starting point for older games.")
        case .dxmt: return localized("DirectX 10 and 11 via Metal for 64-bit games.")
        case .d3dMetal: return localized("Apple’s graphics layer for evaluating 64-bit DirectX 11 and 12 games.")
        case .dxvk: return localized("DirectX 10 and 11 via Vulkan for 32-bit and 64-bit games.")
        }
    }
    var downloadSize: String {
        switch self {
        case .dxvk: return "3 MB"
        case .dxmt: return "34 MB"
        case .d3dMetal: return "239 MB"
        case .standard: return localized("Built in")
        }
    }
    var available: Bool {
        if self == .standard || self == .dxvk { return true }
        guard #available(macOS 15, *) else { return false }
        #if arch(arm64)
        return true
        #else
        return self != .d3dMetal
        #endif
    }
}

enum GraphicsStore {
    static let engine = Engine.sikarugir
    static let directory = engine.directory.appending(path: "dxmt-0.81")
    static let executable = directory.appending(path: "wswine.bundle/bin/wine")
    private static let package = Package(file: "dxmt-v0.81.tar.gz",
        source: URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz")!,
        digest: "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3")
    private static let components = ["x86_64-unix/winemetal.so", "x86_64-windows/winemetal.dll",
        "x86_64-windows/d3d11.dll", "x86_64-windows/d3d10core.dll", "x86_64-windows/dxgi.dll"]

    static let dxvk = engine.directory.appending(path: "dxvk-macos-1.10.3")
    static let bridges = ["d3d11", "d3d12", "dxgi", "atidxx64", "nvapi64", "nvngx"]
    static let apple = engine.directory.appending(path: "gptk-3.0-3")
    static let dxvkArchive = "dxvk-macOS-async-v1.10.3-20230507-repack-builtin"
    static let dxvkPackage = Package(file: "dxvk.tar.gz",
        source: URL(string: "https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/\(dxvkArchive).tar.gz")!,
        digest: "810b1e5caf8ce975b784fae866a130ad23fa0ea233b0e5609cbc4a45f3ef6f00")
    static let applePackage = Package(file: "gptk.tar.xz",
        source: URL(string: "https://github.com/Gcenx/game-porting-toolkit/releases/download/Game-Porting-Toolkit-3.0-3/game-porting-toolkit-3.0-3.tar.xz")!,
        digest: "d377683937340f914823dbb2e1252b329cbf834ff58907d0293db8cebf0e392e")

    static func selected(_ name: String, under root: URL = SpaceStorage.root) -> GraphicsLayer {
        guard let folder = try? SpaceStorage.checkedSpace(name, under: root) else { return .standard }
        if let data = try? String(contentsOf: folder.appending(path: ".vintide-graphics"), encoding: .utf8),
           let layer = GraphicsLayer(rawValue: data) { return layer }
        return FileManager.default.fileExists(atPath: folder.appending(path: ".vintide-metal").path) ? .dxmt : .standard
    }

    static func layer(for args: [String], under root: URL = SpaceStorage.root) -> GraphicsLayer {
        guard args.count > 1, ["run", "exec", "config"].contains(args[0]) else { return .standard }
        return selected(args[1], under: root)
    }

    static func configure(_ environment: inout [String: String], args: [String],
                          under root: URL = SpaceStorage.root, creatingGenshin: Bool = false) throws {
        let mode = layer(for: args, under: root)
        if mode == .dxmt {
            Engine.patchWineCoreAudio(in: directory.appending(path:
                "wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so"))
        } else if mode == .d3dMetal {
            Engine.patchWineCoreAudio(in: apple.appending(path:
                "wine/x86_64-unix/winecoreaudio.so"))
        }
        for key in ["WINEDLLPATH_DXVK", "WINEDLLPATH_DXMT", "WINEDLLPATH_D3DMETAL", "CX_APPLEGPTK_LIBD3DSHARED_PATH", "VK_DRIVER_FILES"] {
            environment.removeValue(forKey: key)
        }
        environment["VINTIDE_WINE"] = engine.path
        environment["VINTIDE_ENGINE_LIBS"] = Engine.libraries(in: engine.directory,
            wineRoot: mode == .dxmt ? directory : engine.directory)
        guard mode.available, ready(mode) else {
            throw SetupError(localized("Open Graphics in this space and set up %@ again or choose another option.", mode.rawValue))
        }
        switch mode {
        case .standard: break
        case .dxmt: environment["VINTIDE_WINE"] = executable.path
        case .d3dMetal:
            environment["WINEDLLPATH_D3DMETAL"] = apple.appending(path: "wine").path
            environment["CX_APPLEGPTK_LIBD3DSHARED_PATH"] = apple.appending(path: "external/libd3dshared.dylib").path
        case .dxvk:
            environment["WINEDLLPATH_DXVK"] = dxvk.path
            environment["VK_DRIVER_FILES"] = dxvk.appending(path: "mvk.json").path
        }

        // Setup, registry helpers and the game share a wineserver. Keep their
        // sync mode consistent, including when another helper starts first.
        guard args.count >= 2 else { return }
        if args[0] == "create" {
            // wineboot starts the server before the space marker can exist.
            guard creatingGenshin else { return }
        } else {
            guard ["exec", "run", "config"].contains(args[0]),
                  let prefix = try? SpaceStorage.checkedSpace(args[1], under: root),
                  FileManager.default.fileExists(atPath: prefix.appending(path: ".vintide-genshin").path)
            else { return }
        }
        if environment["WINEMSYNC"] == nil && environment["WINEFSYNC"] == nil && environment["WINEESYNC"] == nil {
            environment["WINEESYNC"] = "1"
        }
        guard args[0] == "run", args.count >= 3, args[2].hasSuffix("/GenshinImpact.exe") else { return }
        if mode == .dxmt && environment["GST_PLUGIN_FEATURE_RANK"] == nil {
            environment["GST_PLUGIN_FEATURE_RANK"] = "atdec:MAX,avdec_h264:MAX"
        }
    }

    static func ready(_ layer: GraphicsLayer) -> Bool {
        let files = FileManager.default
        switch layer {
        case .standard: return true
        case .dxmt: return files.isExecutableFile(atPath: executable.path)
        case .dxvk: return ["mvk.json", "x86_64-windows/d3d11.dll", "i386-windows/d3d11.dll"]
            .allSatisfy { files.fileExists(atPath: dxvk.appending(path: $0).path) }
        case .d3dMetal: return ["wine/x86_64-unix/d3d11.so", "external/libd3dshared.dylib", "external/D3DMetal.framework/D3DMetal",
            "wine/x86_64-windows/d3d11.dll", "wine/x86_64-windows/d3d12.dll", "wine/x86_64-windows/dxgi.dll"]
            .allSatisfy { files.fileExists(atPath: apple.appending(path: $0).path) }
        }
    }

    static func set(_ mode: GraphicsLayer, for name: String, under root: URL = SpaceStorage.root, report: Engine.Report? = nil) async throws {
        let folder = try SpaceStorage.checkedSpace(name, under: root)
        try await prepareDownload(mode, report: report)
        try Data(mode.rawValue.utf8).write(to: folder.appending(path: ".vintide-graphics"), options: .atomic)
    }

    static func prepareDownload(_ mode: GraphicsLayer, report: Engine.Report? = nil) async throws {
        guard mode.available else { throw SetupError(localized("This graphics option isn’t supported on this Mac.")) }
        if !ready(mode) {
            switch mode {
            case .standard: break
            case .dxmt: try await prepare(report: report)
            case .dxvk, .d3dMetal: try await prepareLayer(mode, report: report)
            }
        }
        try Task.checkCancellation()
        guard ready(mode) else { throw SetupError(localized("The graphics files are incomplete.")) }
    }

    static func prepareLayer(_ mode: GraphicsLayer, archive local: URL? = nil, report: Engine.Report? = nil) async throws {
        let files = FileManager.default
        let stage = engine.directory.appending(path: UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let source = mode == .dxvk ? dxvkPackage : applePackage
        let archive: URL
        if let local {
            try source.verify(local)
            archive = local
        } else {
            archive = try await source.download(into: stage, report: report)
        }
        let build = stage.appending(path: "build")
        try files.createDirectory(at: build, withIntermediateDirectories: false)
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        var args = ["-xf", archive.path, "-C", build.path]
        let target = mode == .dxvk ? dxvk : apple
        if mode == .dxvk {
            args += ["--strip-components=1", dxvkArchive]
        } else {
            let prefix = "Game Porting Toolkit.app/Contents/Resources/wine/lib/"
            args += ["--strip-components=5", prefix + "external"]
            args += bridges.map {
                prefix + "wine/x86_64-windows/" + $0 + ".dll"
            }
        }
        tar.arguments = args
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw SetupError(localized("Couldn’t unpack %@.", mode.rawValue)) }
        if mode == .dxvk {
            let library = engine.directory.appending(path: "Template-1.0.30.app/Contents/Frameworks/libMVK.dylib")
            guard files.fileExists(atPath: library.path) else { throw SetupError(localized("Reinstall Sikarugir to restore Vulkan support.")) }
            let manifest: [String: Any] = ["file_format_version": "1.0.0",
                "ICD": ["library_path": library.path, "api_version": "1.3.0"]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: build.appending(path: "mvk.json"))
        }
        if mode == .d3dMetal {
            let unix = build.appending(path: "wine/x86_64-unix")
            try files.createDirectory(at: unix, withIntermediateDirectories: true)
            for name in bridges {
                try files.createSymbolicLink(atPath: unix.appending(component: name + ".so").path,
                                             withDestinationPath: "../../external/libd3dshared.dylib")
            }
            Engine.patchWineCoreAudio(in: build.appending(path:
                "wine/x86_64-unix/winecoreaudio.so"))
        }
        if files.fileExists(atPath: target.path) {
            _ = try files.replaceItemAt(target, withItemAt: build)
        } else {
            try files.moveItem(at: build, to: target)
        }
    }

    private static func prepare(report: Engine.Report?) async throws {
        let files = FileManager.default
        if files.isExecutableFile(atPath: executable.path) { return }
        let stage = engine.directory.appending(path: UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let archive = try await package.download(into: stage, report: report)
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", stage.path] + components.map { "v0.81/" + $0 }
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw SetupError(localized("Couldn’t unpack the graphics download.")) }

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
        Engine.patchWineCoreAudio(in: directory.appending(path:
            "wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so"))
    }
}
