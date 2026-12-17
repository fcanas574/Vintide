import Foundation

enum SpaceEngine {
    static func choice(_ space: String, under root: URL = SpaceStorage.root) -> Engine? {
        guard let folder = try? SpaceStorage.checkedSpace(space, under: root) else { return nil }
        let file = folder.appending(path: ".vintide-engine")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size < 64,
              let value = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let engine = Engine(rawValue: value)
        if engine == .alloy && !Alloy.permitted(space, under: root) { return nil }
        return engine
    }

    // A game can outlive its parent command.
    // Wait only on this prefix. The timeout stops the waiter, never the server.
    static func requireIdle(_ space: String, under root: URL = SpaceStorage.root) async throws {
        let folder = try SpaceStorage.checkedSpace(space, under: root)
        let current = choice(space, under: root)
        let path = current == .alloy && Engine.alloy.installed ? Alloy.selected(space).path : nil
        guard let binary = path ?? Engine.allCases.first(where: { $0.installed })?.path else { return }
        let waiter = Process()
        waiter.executableURL = URL(filePath: binary).deletingLastPathComponent().appending(path: "wineserver")
        waiter.arguments = ["-w"]
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = folder.path
        if binary == Engine.sikarugir.path { env["DYLD_LIBRARY_PATH"] = Engine.libraries(in: Engine.sikarugir.directory) }
        waiter.environment = env
        waiter.standardOutput = FileHandle.nullDevice
        waiter.standardError = FileHandle.nullDevice
        try waiter.run()
        defer { if waiter.isRunning { waiter.terminate() } }
        for _ in 0..<20 where waiter.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard !waiter.isRunning else {
            throw SetupError("Quit \(space) and its apps before switching engines. If the launcher is still in the menu bar, choose Exit there and try again.")
        }
        guard waiter.terminationStatus == 0 else {
            throw SetupError("Couldn’t check whether \(space) is still running. Its settings haven’t changed.")
        }
    }

    static func save(_ engine: Engine?, for space: String, under root: URL = SpaceStorage.root) throws {
        if engine == .alloy && !Alloy.permitted(space, under: root) {
            throw SetupError(localized("This folder isn’t a Vintide space."))
        }
        let file = try SpaceStorage.checkedSpace(space, under: root).appending(path: ".vintide-engine")
        try Data((engine?.rawValue ?? "").utf8).write(to: file, options: .atomic)
    }
}

struct SetupPlan {
    var engine: Engine
    var graphics: GraphicsLayer

    static let chip: String = {
        var size = 0
        let key = "machdep.cpu.brand_string"
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var name = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &name, &size, nil, 0) == 0 else { return "" }
        return String(cString: name).replacingOccurrences(of: "Apple ", with: "")
    }()

    static func suggested(for launcher: Launcher?, details: Compatibility.Details?,
                          needsDX12: Bool = false, chip: String = chip, engines: [Engine] = Engine.available,
                          layers: [GraphicsLayer] = GraphicsLayer.allCases.filter(\.available)) -> SetupPlan? {
        guard let first = engines.first else { return nil }
        if needsDX12 && engines.contains(.sikarugir) && layers.contains(.d3dMetal) {
            return SetupPlan(engine: .sikarugir, graphics: .d3dMetal)
        }
        if launcher == .epic && engines.contains(.stable) && (first == .stable || !layers.contains(.dxmt)) {
            return SetupPlan(engine: .wineDXVK, graphics: .dxvk)
        }
        let engine = launcher == nil && engines.contains(.stable) ? Engine.stable : first
        guard launcher != nil, engine == .sikarugir else { return SetupPlan(engine: engine, graphics: .standard) }
        let fallback: GraphicsLayer = layers.contains(.dxmt) ? .dxmt : .standard
        guard let details else { return SetupPlan(engine: engine, graphics: fallback) }
        let candidates = details.reviews.filter { report in
            report.wineBased && report.playable && layers.contains { $0.rawValue == report.layer }
        }
        let local = candidates.filter { $0.chip.caseInsensitiveCompare(chip) == .orderedSame }
        let votes = Dictionary(grouping: local.isEmpty ? candidates : local, by: \.layer)
        let order = [fallback, .dxmt, .dxvk, .d3dMetal, .standard]
        let best = order.max { votes[$0.rawValue, default: []].count < votes[$1.rawValue, default: []].count }
        return SetupPlan(engine: engine, graphics: best ?? fallback)
    }
}
