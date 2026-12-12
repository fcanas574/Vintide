import Foundation

@main
struct CatalogTests {
    static func main() async throws {
        func engines(_ major: Int, _ minor: Int = 0) -> [Engine] {
            Engine.choices(on: .init(majorVersion: major, minorVersion: minor, patchVersion: 0), appleSilicon: true)
        }
        precondition(engines(14, 5) == [.stable])
        precondition(engines(14, 6) == [.sikarugir, .stable])
        precondition(engines(27) == [.sikarugir, .stable])
        precondition(engines(28).isEmpty)
        precondition(Engine.stable.path != Engine.sikarugir.path)
        let old = "Installed REG_DWORD 0x1\r\nVersion REG_SZ 14.42.34433.0\r\n"
        let current = "Installed REG_DWORD 0x1\r\nVersion REG_SZ v14.44.35211.00\r\nlog"
        precondition(!Launcher.runtimeReady(old))
        precondition(Launcher.runtimeReady(current))
        precondition(!Launcher.runtimeReady("Version REG_SZ v14.44.35211.00"))
        for item in Launcher.allCases {
            var completed = Set<String>()
            var downloads = [String]()
            var created = false
            func run(_ args: [String]) async throws -> String {
                switch args[0] {
                case "list": return created ? item.rawValue : ""
                case "create": precondition(!created); created = true
                case "exec": return completed.contains(args.last!) ? current : old
                case "run":
                    precondition(created && args[1] == item.rawValue)
                    if args[2].contains("x86") { completed.insert("/reg:32") }
                    if args[2].contains("x64") { completed.insert("/reg:64") }
                case "apps": return "/Program Files/App/" + item.executable.uppercased()
                default: fatalError()
                }
                return ""
            }
            for _ in 0..<2 {
                try await item.install(run: run, fetch: { package, folder in
                    downloads.append(package.file)
                    return folder.appending(path: package.file)
                }, progress: { _ in })
            }
            precondition(downloads == ["VC_redist.x86.exe", "VC_redist.x64.exe", item.package.file, item.package.file])
        }
        do {
            try Launcher.steam.package.verify(URL(filePath: #filePath))
            fatalError("Accepted an invalid download")
        } catch is SetupError {}
        if let folder = CommandLine.arguments.dropFirst().first {
            for package in Launcher.dependencies.map({ $0.1 }) + Launcher.allCases.map(\.package) {
                try package.verify(URL(filePath: folder).appending(path: package.file))
            }
        }
        print("Catalog checks passed")
    }
}
