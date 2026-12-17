import Foundation
import CryptoKit

struct LibraryApp: Identifiable, Sendable {
    let title: String
    let icon: URL?
    let file: URL
    var launcher: Launcher? = nil
    var arguments: [String] = []
    var epicID: String?
    var service: String? { launcher.map { $0 == .epic ? "Epic" : "Steam" } }
    var id: String { file.path + "\n" + arguments.joined(separator: "\n") }

    func command(in space: String, under folder: URL = SpaceStorage.root) -> [String] {
        if launcher == .epic { return ["exec", space, "start"] + arguments }
        var command = ["run", space, file.path] + arguments
        // Black Mesa's newer menu can render without text under WineD3D.
        // Keep the Steam ID last in arguments for graphics detection.
        if launcher == .steam, arguments == ["-applaunch", "362890"] {
            command += ["-oldgameui", "+m_rawinput", "1", "+m_filter", "0"]
        }
        // Only opt in when the local Alloy helper still matches its install receipt.
        if launcher == .steam, arguments == ["-applaunch", "3405340"],
           SpaceEngine.choice(space, under: folder) == .alloy, Alloy.permitted(space, under: folder),
           let root = try? SpaceStorage.checkedSpace(space, under: folder),
           let receipt = (try? String(contentsOf: root.appending(path: ".vintide-megabonk"), encoding: .utf8))?
               .trimmingCharacters(in: .whitespacesAndNewlines) {
            let dll = file.deletingLastPathComponent().appending(path: "steamapps/common/Megabonk/d3d11.dll")
            if let info = try? dll.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               info.isRegularFile == true, (info.fileSize ?? Int.max) < 65536,
               let data = try? Data(contentsOf: dll),
               SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == receipt {
                command.append("-force-d3d12")
            }
        }
        return command
    }

    static func plain(_ file: URL) -> Self {
        Self(title: file.deletingPathExtension().lastPathComponent, icon: file, file: file)
    }
}

enum AppLibrary {
    private static func helper(_ file: URL) -> Bool {
        let path = file.path.lowercased()
        let name = file.lastPathComponent.lowercased()
        return ["unins", "setup.", "update.", "unitycrashhandler", "crashreport", "vc_redist", "vcredist",
                "dxsetup.", "ue4prereq", "ueprereq"].contains(where: name.hasPrefix) ||
            ["/_commonredist/", "/common files/", "/windows nt/accessories/", "/windows media player/",
             "/internet explorer/", "/appdata/local/temp/", "/epic games/launcher/",
             "/epic games/epic online services/"].contains(where: path.contains)
    }

    static func installed(_ paths: String, drive: URL) -> [LibraryApp] {
        let files = paths.split(separator: "\n").map { URL(filePath: String($0)) }
        var result = [LibraryApp]()
        var excluded = [String]()
        for item in Launcher.allCases {
            guard let file = item.location(in: paths) else { continue }
            let folder = file.deletingLastPathComponent()
            if item == .steam {
                result.append(LibraryApp(title: item.title, icon: file, file: file))
                if folder.lastPathComponent.lowercased() == "steam" ||
                    FileManager.default.fileExists(atPath: folder.appending(path: "steamapps").path) {
                    excluded.append(folder.path + "/")
                }
                result += steamGames(file, files: files, drive: drive)
            } else {
                // Keep games from older installs playable without advertising the old launcher.
                excluded.append(file.path)
                let games = epicGames(file, files: files, drive: drive)
                excluded += games.map { $0.folder.path + "/" }
                result += games.map(\.app)
            }
        }
        if drive.deletingLastPathComponent().lastPathComponent == EpicLibrary.space,
           let library = try? EpicLibrary(root: drive.deletingLastPathComponent().deletingLastPathComponent()) {
            result += library.installed()
            excluded.append(library.games.path + "/")
        }
        let launchers = Set(result.map(\.file))
        for file in files where !launchers.contains(file) && !helper(file) &&
            !excluded.contains(where: file.path.hasPrefix) {
            result.append(.plain(file))
        }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // Treat launcher metadata as untrusted. Do not follow links out of the space.
    private static func manifests(_ folder: URL, drive: URL, ext: String) -> [URL] {
        let root = drive.resolvingSymlinksInPath().path + "/"
        guard folder.resolvingSymlinksInPath().path.hasPrefix(root),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { file in
            guard file.pathExtension.lowercased() == ext,
                  let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            else { return false }
            return info.isRegularFile == true && info.isSymbolicLink == false && (info.fileSize ?? 0) <= 2_097_152
        }
    }

    private static func steamGames(_ steam: URL, files: [URL], drive: URL) -> [LibraryApp] {
        let apps = steam.deletingLastPathComponent().appending(path: "steamapps")
        return manifests(apps, drive: drive, ext: "acf").compactMap { manifest in
            guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { return nil }
            var fields = [String: String]()
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
                if parts.count == 5 { fields[parts[1].lowercased()] = String(parts[3]) }
            }
            guard let id = fields["appid"], let number = UInt32(id), number > 0, number != 228980,
                  manifest.lastPathComponent == "appmanifest_\(number).acf",
                  let flags = UInt32(fields["stateflags"] ?? ""), flags & 4 != 0,
                  let title = fields["name"], !title.isEmpty,
                  let dir = fields["installdir"], !dir.isEmpty, dir != ".", dir != "..", !dir.contains("/")
            else { return nil }
            let folder = apps.appending(path: "common").appending(component: dir)
            let candidates = files.filter { $0.path.hasPrefix(folder.path + "/") && !helper($0) }
            guard !candidates.isEmpty else { return nil }
            let icon = candidates.first { $0.deletingPathExtension().lastPathComponent.lowercased() == dir.lowercased() }
                ?? candidates.min { $0.path.count < $1.path.count }
            return LibraryApp(title: title, icon: icon, file: steam, launcher: .steam, arguments: ["-applaunch", id])
        }
    }

    private static func epicGames(_ epic: URL, files: [URL], drive: URL) -> [(folder: URL, app: LibraryApp)] {
        let directory = drive.appending(path: "ProgramData/Epic/EpicGamesLauncher/Data/Manifests")
        return manifests(directory, drive: drive, ext: "item").compactMap { manifest in
            guard let data = try? Data(contentsOf: manifest),
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  fields["bIsIncompleteInstall"] as? Bool != true,
                  let title = fields["DisplayName"] as? String, !title.isEmpty,
                  let location = fields["InstallLocation"] as? String,
                  let exe = fields["LaunchExecutable"] as? String,
                  location.lowercased().hasPrefix("c:\\"),
                  let encoded = location.replacingOccurrences(of: "\\", with: "/").addingPercentEncoding(withAllowedCharacters: .alphanumerics)
            else { return nil }
            let relative = location.dropFirst(3).replacingOccurrences(of: "\\", with: "/")
            let folder = drive.appending(path: relative).standardizedFileURL
            let target = folder.appending(path: exe.replacingOccurrences(of: "\\", with: "/")).standardizedFileURL
            guard folder.path.hasPrefix(drive.path + "/"), target.path.hasPrefix(folder.path + "/"),
                  let icon = files.first(where: { $0.path.caseInsensitiveCompare(target.path) == .orderedSame })
            else { return nil }
            let uri = "com.epicgames.launcher://apps/\(encoded)?action=launch&silent=true"
            return (folder, LibraryApp(title: title, icon: icon, file: epic, launcher: .epic, arguments: [uri]))
        }
    }
}
