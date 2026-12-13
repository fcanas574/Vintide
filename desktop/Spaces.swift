import Foundation

enum SpaceStorage {
    static var root: URL {
        if let path = ProcessInfo.processInfo.environment["VINTIDE_HOME"], path.hasPrefix("/") {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory.appending(path: "Vintide/Bottles", directoryHint: .isDirectory)
    }

    static func checkedSpace(_ name: String, under folder: URL = root) throws -> URL {
        let space = folder.appending(component: name, directoryHint: .isDirectory)
        let files = FileManager.default
        guard name.range(of: #"^[A-Za-z0-9 _-]{1,64}$"#, options: .regularExpression) != nil,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              try files.attributesOfItem(atPath: space.path)[.type] as? FileAttributeType == .typeDirectory,
              try files.attributesOfItem(atPath: space.appending(path: ".vintide").path)[.type] as? FileAttributeType == .typeRegular,
              try files.attributesOfItem(atPath: space.appending(path: "drive_c").path)[.type] as? FileAttributeType == .typeDirectory
        else { throw SetupError(localized("This folder isn’t a Vintide space.")) }
        return space
    }

    static func trash(_ name: String, under folder: URL = root) throws {
        let space = try checkedSpace(name, under: folder)
        try FileManager.default.trashItem(at: space, resultingItemURL: nil)
    }
}

struct NearbyInstaller: Identifiable, Sendable {
    let file: URL
    let title: String
    let relativePath: String
    var id: URL { file }

    private static func label(_ name: String) -> String? {
        let normalized = name.lowercased()
        switch normalized {
        case "dxsetup.exe", "directx_jun2010_redist.exe": return "DirectX"
        case "xnafx40_redist.msi", "xnafx31_redist.msi": return "Microsoft XNA"
        case "ue4prereqsetup_x64.exe", "ue4prereqsetup_x86.exe", "ueprereqsetup_x64.exe":
            return "Unreal Engine prerequisites"
        case "oalinst.exe": return "OpenAL"
        case "microsoftedgewebview2setup.exe", "microsoftedgewebview2runtimeinstallerx64.exe",
             "microsoftedgewebview2runtimeinstallerx86.exe": return "Microsoft Edge WebView2"
        default: break
        }
        if normalized.range(of: #"^vc[._-]?redist[._-]?(x86|x64)([._-][0-9]{4})?\.exe$"#, options: .regularExpression) != nil {
            return normalized.contains("x86") ? "Visual C++ (32-bit)" : "Visual C++ (64-bit)"
        }
        if normalized.range(of: #"^(windowsdesktop-runtime|dotnet-runtime)-[0-9.]+-win-(x86|x64)\.exe$|^(dotnetfx[0-9]+|ndp[0-9]+-x86-x64-allos-enu)\.exe$"#, options: .regularExpression) != nil {
            return "Microsoft .NET"
        }
        return nil
    }

    static func scan(beside app: URL) throws -> [NearbyInstaller] {
        let name = app.lastPathComponent.lowercased()
        guard app.pathExtension.lowercased() == "exe", label(name) == nil,
              !["steam.exe", "steamsetup.exe", "epicgameslauncher.exe", "epicgamesinstaller.exe"].contains(name) else { return [] }
        let root = app.deletingLastPathComponent()
        let known = ["redist", "_redist", "redists", "redistributables", "_commonredist", "commonredist",
                     "_installer", "__installer", "prereq", "prerequisites", "prereqs", "dependencies", "directx", "vcredist", "support"]
        var queue = [(root, 0)]
        var results = [NearbyInstaller]()
        while let (folder, depth) = queue.popLast() {
            try Task.checkCancellation()
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
            guard let entries = try? FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else {
                if depth == 0 { throw SetupError(localized("Couldn’t read the folder containing this app.")) }
                continue
            }
            for url in entries {
                guard let info = try? url.resourceValues(forKeys: keys), info.isSymbolicLink == false else { continue }
                let filename = url.lastPathComponent
                if info.isDirectory == true, depth < 4, depth > 0 || known.contains(filename.lowercased()) {
                    queue.append((url, depth + 1))
                } else if info.isRegularFile == true, let title = label(filename) {
                    results.append(NearbyInstaller(file: url, title: title,
                        relativePath: url.pathComponents.suffix(depth + 1).joined(separator: "/")))
                }
            }
        }
        return results.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }
}

struct LaunchRequest: Identifiable {
    let id = UUID()
    let space: String
    let app: URL
    let installers: [NearbyInstaller]
}
