import SwiftUI
import AppKit

struct LiveRenderer: Equatable, Sendable {
    let api: String
    let fallback: Bool

    static func unity(_ log: String) -> Self? {
        var requested12 = false
        var header = false
        for line in log.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text == "Forcing GfxDevice: Direct3D 12" || text.contains("d3d12: failed to create D3D11On12") {
                requested12 = true
            }
            if header, text.hasPrefix("Version:") {
                let fields = text.split(whereSeparator: \.isWhitespace)
                guard fields.count >= 3, fields[1] == "Direct3D" else { return nil }
                switch fields[2].split(separator: ".").first {
                case "12": return Self(api: "DX12", fallback: false)
                case "11": return Self(api: "DX11", fallback: requested12)
                default: return nil
                }
            }
            header = text == "Direct3D:"
        }
        return nil
    }

    // A previous run's Player.log can survive for months. Only use a log held
    // open by this running game, inside the selected space.
    static func detect(pid: pid_t, users: URL) -> Self? {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0, bytes < 1024 * 1024 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 8)
        let capacity = Int32(files.count * stride)
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, capacity)
        guard size > 0 else { return nil }
        for fd in files.prefix(Int(size) / stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var info = vnode_fdinfowithpath()
            let length = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, length) == length else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            guard path.hasSuffix("/Player.log"), path.hasPrefix(users.path + "/"),
                  path.contains("/AppData/LocalLow/"),
                  let handle = FileHandle(forReadingAtPath: path) else { continue }
            defer { try? handle.close() }
            var statInfo = stat()
            guard fstat(handle.fileDescriptor, &statInfo) == 0,
                  statInfo.st_ino == info.pvip.vip_vi.vi_stat.vst_ino,
                  let data = try? handle.read(upToCount: 65536) else { continue }
            return unity(String(decoding: data, as: UTF8.self))
        }
        return nil
    }
}

struct LiveRendererView: View {
    let space: String
    @State private var games: [String: LiveRenderer] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(games.keys.sorted(), id: \.self) { name in
                if let renderer = games[name] {
                    HStack {
                        Image(systemName: "gamecontroller.fill")
                        Text(verbatim: name)
                        Text(verbatim: renderer.fallback ? "DX12 → DX11" : renderer.api)
                            .fontWeight(.bold).foregroundStyle(renderer.fallback ? Color.orange : Color.green)
                    }
                    .font(.callout).padding(.horizontal, 12).padding(.vertical, 5)
                    .background(.thinMaterial, in: Capsule())
                }
            }
        }.task(id: space) {
            guard let root = try? SpaceStorage.checkedSpace(space) else { return }
            let users = root.resolvingSymlinksInPath().appending(path: "drive_c/users")
            while !Task.isCancelled {
                let candidates = NSWorkspace.shared.runningApplications.compactMap { app -> (pid_t, String)? in
                    guard let url = app.executableURL, url.pathExtension.lowercased() == "exe",
                          !["steam.exe", "steamwebhelper.exe", "explorer.exe", "unitycrashhandler64.exe"]
                            .contains(url.lastPathComponent.lowercased()) else { return nil }
                    return (app.processIdentifier, url.deletingPathExtension().lastPathComponent)
                }
                let found = await Task.detached(priority: .utility) {
                    var results = [String: LiveRenderer]()
                    for (pid, name) in candidates {
                        if let renderer = LiveRenderer.detect(pid: pid, users: users) { results[name] = renderer }
                    }
                    return results
                }.value
                if !Task.isCancelled, games != found { games = found }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
