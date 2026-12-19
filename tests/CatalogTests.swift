import Foundation
import CryptoKit

@main
struct CatalogTests {
    static func main() async throws {
        let requested = "Forcing GfxDevice: Direct3D 12\r\n"
        precondition(LiveRenderer.unity(requested) == nil)
        precondition(LiveRenderer.unity("Version: Direct3D 12") == nil)
        let header = "Direct3D:\r\n    Version:         Direct3D "
        let dx11 = header + "11.0 [level 11.1]"
        precondition(LiveRenderer.unity(dx11) == LiveRenderer(api: "DX11", fallback: false))
        precondition(LiveRenderer.unity(requested + dx11) == LiveRenderer(api: "DX11", fallback: true))
        precondition(LiveRenderer.unity(requested + header + "12 [level 11.1]") == LiveRenderer(api: "DX12", fallback: false))
        precondition(InstallerWindow(file: URL(filePath: "VC_redist.x86.exe"))?.title == "Visual C++ (32-bit)")
        precondition(InstallerWindow(file: URL(filePath: "VC_redist.x64.exe"))?.title == "Visual C++ (64-bit)")
        precondition(InstallerWindow(file: URL(filePath: "Epic.msi")) == nil)
        precondition(InstallerWindow(file: URL(filePath: "SteamSetup.exe")) == nil)
        let missing = CommandError(details: "Exit status 53\nerr:module:import_dll Library MSVCP140.dll (which is needed by C:/private/game.exe) not found")
        precondition(missing.launchCode == "53 · msvcp140.dll")
        precondition(CommandError(details: "Exit status 1\nprivate/user.dll not found").launchCode == "1")
        precondition(CommandError(details: "Exit status 5\n").launchCode == "5")
        precondition(CommandError(details: "Exit status 5\ninitDriver Failed").launchCode.contains("driver"))
        precondition(CommandError(details: "Exit status 5\nUnhandled exception 0xc0000005").launchCode.contains("0xC0000005"))
        let driver = CommandError(details: "Exit status 5\ninitDriver Failed: Error [4,1114,0] /Users/private\ncode=c0000005")
        precondition(driver.exitedWithFive && driver.launchCode.contains("[4,1114,0]"))
        precondition(driver.launchCode.contains("0xC0000005") && !driver.launchCode.contains("private"))
        let services = try WineServiceLog()
        let missingLoader = "err:module:import_dll Library WDFLDR.SYS (needed by C:/private/HoYoKProtect.sys) not found\n"
        try services.writer.write(contentsOf: Data(missingLoader.utf8))
        let start = services.markLaunch()
        precondition(services.messages(since: start).isEmpty)
        try services.writer.write(contentsOf: Data(missingLoader.utf8))
        try services.writer.write(contentsOf: Data(repeating: 65, count: 140000))
        let captured = CommandError(details: driver.details + "\n" + services.messages(since: start))
        precondition(captured.missingDriverLoader && captured.launchCode.contains("wdfldr.sys"))
        precondition(captured.genshinRecovery == .incompatibleDriver)
        precondition(CommandError(details: "Exit status 1\n" + missingLoader).genshinRecovery == .incompatibleDriver)
        precondition(CommandError(details: "Exit status 5\n").genshinRecovery == .verifyFiles)
        precondition(CommandError(details: "Exit status 1\n").genshinRecovery == nil)
        precondition(!captured.launchCode.contains("private") && !driver.missingDriverLoader)
        precondition(!CommandError(details: "hoyokprotect.sys\nother wdfldr.sys not found").missingDriverLoader)
        precondition(GenshinNetwork.hasLocalRedirect("127.0.0.1 localhost game.hoyoverse.com"))
        precondition(!GenshinNetwork.hasLocalRedirect("# 0.0.0.0 mihoyo.com\n127.0.0.1 notmihoyo.com"))
        let coreAudioFolder = FileManager.default.temporaryDirectory
            .appending(path: "vintide-coreaudio-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: coreAudioFolder,
            withIntermediateDirectories: true)
        let coreAudio = coreAudioFolder.appending(path: "winecoreaudio.so")
        var fixture = Array("prefix".utf8)
        fixture.append(contentsOf: "auoudef ".utf8)
        fixture.append(contentsOf: "middle".utf8)
        fixture.append(contentsOf: "auoudef ".utf8)
        fixture.append(contentsOf: "suffix".utf8)
        try Data(fixture).write(to: coreAudio)

        Engine.patchWineCoreAudio(in: coreAudio)
        fixture = Array(try Data(contentsOf: coreAudio))
        var expectedFixture = Array("prefix".utf8)
        expectedFixture.append(contentsOf: "auouahal".utf8)
        expectedFixture.append(contentsOf: "middle".utf8)
        expectedFixture.append(contentsOf: "auoudef ".utf8)
        expectedFixture.append(contentsOf: "suffix".utf8)
        precondition(fixture == expectedFixture)

        let patchedBytes = fixture
        Engine.patchWineCoreAudio(in: coreAudio)
        let reread = try Data(contentsOf: coreAudio)
        precondition(Array(reread) == patchedBytes)

        let missingCoreAudio = coreAudioFolder.appending(path: "missing-winecoreaudio.so")
        Engine.patchWineCoreAudio(in: missingCoreAudio)
        precondition(!FileManager.default.fileExists(atPath: missingCoreAudio.path))
        try FileManager.default.removeItem(at: coreAudioFolder)
        try await checkAppUpdates()
        try await checkSpaceFiles()
        try checkLibrary()
        try await checkEpicLibrary()
        try checkEpicAchievements()
        try checkCompatibility()
        try checkStores()
        try checkDX12()
        try await checkMouseRecovery()
        try await checkGenshinProfile()
        func engines(_ major: Int, _ minor: Int = 0) -> [Engine] {
            Engine.choices(on: .init(majorVersion: major, minorVersion: minor, patchVersion: 0), appleSilicon: true)
        }
        precondition(engines(14, 5) == [.stable])
        precondition(engines(14, 6) == [.sikarugir, .stable])
        precondition(engines(26, 1) == [.sikarugir, .stable])
        precondition(engines(26, 2) == [.sikarugir, .stable, .alloy])
        precondition(engines(27) == [.sikarugir, .stable, .alloy])
        precondition(!Engine.options(for: nil, engines: engines(27)).contains(.alloy))
        precondition(!Engine.options(for: "Genshin Impact 2", engines: engines(27)).contains(.alloy))
        precondition(!Engine.choices(on: .init(majorVersion: 27, minorVersion: 0, patchVersion: 0),
                                     appleSilicon: false).contains(.alloy))
        try await checkAlloy()
        precondition(engines(28).isEmpty)
        precondition(Engine.options(for: Launcher.epic.rawValue, engines: engines(27)) == [.sikarugir, .wineDXVK, .alloy])
        precondition(Engine.options(for: Launcher.steam.rawValue, engines: engines(27)) == [.sikarugir, .stable, .alloy])
        precondition(Engine.options(for: Launcher.epic.rawValue, engines: engines(28)).isEmpty)
        precondition(SetupPlan.suggested(for: .epic, details: nil, engines: [.stable])?.engine == .wineDXVK)
        let badCPU = NSError(domain: NSPOSIXErrorDomain, code: Int(EBADARCH))
        let wrappedCPU = NSError(domain: NSCocoaErrorDomain, code: 0, userInfo: [NSUnderlyingErrorKey: badCPU])
        var attempts = 0
        try Engine.sikarugir.checkLaunch(component: "wine", translation: { true }) {
            attempts += 1
            if attempts == 1 { throw wrappedCPU }
            return true
        }
        precondition(attempts == 2)
        for works in [true, false] {
            do {
                try Engine.stable.checkLaunch(component: "wineserver", translation: { works }) { throw badCPU }
                preconditionFailure()
            } catch {
                precondition(error.localizedDescription.contains("wineserver") == works)
                precondition(error.localizedDescription.contains("Rosetta"))
            }
        }
        do {
            try Engine.stable.checkLaunch(component: "wine", translation: { preconditionFailure() }) {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
            }
            preconditionFailure()
        } catch { precondition(!error.localizedDescription.contains("Rosetta")) }
        precondition(Engine.stable.path != Engine.sikarugir.path)
        let old = "Installed REG_DWORD 0x1\r\nVersion REG_SZ 14.42.34433.0\r\n"
        let current = "Installed REG_DWORD 0x1\r\nVersion REG_SZ v14.44.35211.00\r\nlog"
        precondition(!Launcher.runtimeReady(old))
        precondition(Launcher.runtimeReady(current))
        precondition(!Launcher.runtimeReady("Version REG_SZ v14.44.35211.00"))
        var verified = false
        var gameDownloads = [String]()
        for _ in 0..<2 {
            try await Launcher.ensureRuntimes(in: "Genshin Impact 2", run: { args in
                precondition(args[1] == "Genshin Impact 2")
                if args.first == "run" { verified = true; return "" }
                return args.last == "/reg:32" || verified ? current : old
            }, download: { package, _ in
                gameDownloads.append(package.file)
                return URL(filePath: "/tmp/" + package.file)
            }, progress: { _ in }, missing: { _, _ in fatalError("Missing runtime") })
        }
        precondition(gameDownloads == ["VC_redist.x64.exe"])
        for item in Launcher.allCases {
            var completed = Set<String>()
            var downloads = [String]()
            var created = false
            var messages = [String]()
            var prepared = 0
            var installedLauncher = false
            func run(_ args: [String]) async throws -> String {
                if item == .epic { precondition(["list", "create", "exec", "run"].contains(args[0])) }
                switch args[0] {
                case "list": return created ? item.rawValue : ""
                case "create": precondition(!created); created = true
                case "exec": return completed.contains(args.last!) ? current : old
                case "run":
                    precondition(created && args[1] == item.rawValue)
                    if args[2].hasSuffix(Launcher.steamInstaller.file) { installedLauncher = true }
                    if args[2].contains("x86") { completed.insert("/reg:32") }
                    if args[2].contains("x64") { completed.insert("/reg:64") }
                case "apps": return installedLauncher ? "/Program Files/App/" + item.executable.uppercased() : ""
                default: fatalError()
                }
                return ""
            }
            for _ in 0..<2 {
                try await item.install(run: run, fetch: { package, folder in
                    downloads.append(package.file)
                    return folder.appending(path: package.file)
                }, prepareMetal: { precondition(!installedLauncher); prepared += 1 }, progress: { messages.append($0) })
            }
            precondition(created && prepared == 1)
            if item == .epic {
                precondition(downloads == ["VC_redist.x86.exe", "VC_redist.x64.exe"] && !installedLauncher)
                precondition(completed == ["/reg:32", "/reg:64"])
                continue
            }
            precondition(messages.filter { $0.hasPrefix("Opening Visual C++") }.count == 2)
            precondition(!messages.contains { $0.hasPrefix("Follow") })
            precondition(downloads == ["VC_redist.x86.exe", "VC_redist.x64.exe", Launcher.steamInstaller.file, Launcher.steamInstaller.file])
        }
        let paths = "/Apps/Backup/steam.exe\n/Program Files (x86)/Steam/Steam.exe\n"
        precondition(Launcher.steam.location(in: paths)?.path == "/Program Files (x86)/Steam/Steam.exe")
        precondition(Launcher.steam.location(in: "/Downloads/SteamSetup.exe") == nil)
        // A nonzero exit and diagnostic text alone cannot tell us whether a new install succeeded.
        let diagnostic = "0130:err:environ:init_peb starting SteamSetup.exe in experimental wow64 mode"
        for scenario in ["missing", "new", "reinstall"] {
            var attempted = false
            func runSteam(_ args: [String]) async throws -> String {
                switch args[0] {
                case "list": return "Steam\n"
                case "exec": return current
                case "apps":
                    return scenario == "reinstall" || (scenario == "new" && attempted)
                        ? "/Program Files (x86)/Steam/Steam.exe" : "/Program Files/Other.exe"
                case "run":
                    precondition(args.count == 4 && args.last == "/S")
                    attempted = true
                    throw CommandError(details: diagnostic)
                default: fatalError("An existing space must be reused")
                }
            }
            do {
                try await Launcher.steam.install(run: runSteam, fetch: { package, folder in
                    precondition(package.file == "SteamSetup.exe")
                    return folder.appending(path: package.file)
                }, progress: { _ in })
                precondition(scenario == "new")
            } catch let issue as InstallationIssue {
                precondition(scenario != "new" && issue.canRetry && issue.details == diagnostic)
                precondition(!issue.message.contains("wow64") && !issue.title.contains("wow64"))
                precondition(issue.title.contains("reinstall") == (scenario == "reinstall"))
            }
        }
        do {
            try Launcher.steamInstaller.verify(URL(filePath: #filePath))
            fatalError("Accepted an invalid download")
        } catch is SetupError {}
        if let folder = CommandLine.arguments.dropFirst().first {
            for package in Launcher.dependencies.map({ $0.1 }) + [Launcher.steamInstaller] {
                try package.verify(URL(filePath: folder).appending(path: package.file))
            }
        }
        print("Catalog checks passed")
    }

    static func checkAlloy() async throws {
        let feed = try Data(contentsOf: URL(filePath: "engines/alloy.json"))
        let sig = try Data(contentsOf: URL(filePath: "engines/alloy.sig"))
        let info = NSDictionary(contentsOfFile: "desktop/Info.plist")!
        let key = Data(base64Encoded: info["SUPublicEDKey"] as! String)!
        func validated(_ bytes: Data, major: Int = 27, minor: Int = 99) -> Alloy? {
            try? Alloy.verified(bytes, signature: Data(base64Encoded: sig, options: .ignoreUnknownCharacters)!,
                key: key, macOS: .init(majorVersion: major, minorVersion: minor, patchVersion: 0))
        }
        precondition(validated(feed)?.revision ?? 0 >= Alloy.baseline.revision)
        precondition(validated(feed + Data([32])) == nil)
        precondition(validated(feed, major: 26, minor: 1) == nil)
        let signing = Curve25519.Signing.PrivateKey()
        let candidate = Alloy(schema: 1, revision: 2, id: "dxmt-dx12-3.0.1-cx26.3-2",
            sha256: String(repeating: "d", count: 64), bytes: 248343832, minimumMacOS: 26, minimumMinor: 2)
        let payload = try JSONEncoder().encode(candidate)
        let next = try Alloy.verified(payload, signature: signing.signature(for: payload),
            key: signing.publicKey.rawRepresentation, macOS: .init(majorVersion: 27, minorVersion: 0, patchVersion: 0))
        let advance = try Alloy.isNew(next, comparedTo: [.baseline])
        let replay = try Alloy.isNew(.baseline, comparedTo: [next])
        precondition(advance && !replay)
        precondition(Alloy.selected(id: nil, versions: [.baseline, next]) == next)
        precondition(Alloy.selected(id: Alloy.baseline.id, versions: [.baseline, next]) == .baseline)
        precondition(Alloy.selected(id: "missing", versions: [next]) == next)

        // A damaged archive must not create a selectable runtime or disturb an older version.
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bad = root.appending(component: "invalid.tar.xz")
        try Data("not the signed archive".utf8).write(to: bad)
        let result = try? await next.install(report: { _, _ in }, local: bad, root: root)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        precondition(result == nil && files == [bad.lastPathComponent])
    }

    static func checkGenshinProfile() async throws {
        for dedicated in [false, true] {
            let space = dedicated ? "Genshin Impact 2" : "Epic Games Launcher"
            let key = dedicated ? #"HKCU\Software\Wine"# : #"HKCU\Software\Wine\AppDefaults\GenshinImpact.exe"#
            var writes = 0
            for _ in 0..<2 {
                try await Launcher.prepareGenshinProfile(in: space, standalone: dedicated) { args in
                    precondition(args.prefix(3) == ["exec", space, "reg"] && args[4] == key)
                    if args[3] == "query" {
                        if writes == 0 { throw CommandError(details: "Exit status 1") }
                        return "    Version   REG_SZ   win11\r\n"
                    }
                    precondition(args[3] == "add" && args.suffix(3) == ["/d", "win11", "/f"])
                    writes += 1
                    return ""
                }
            }
            precondition(writes == 1)
        }
        do {
            try await Launcher.prepareGenshinProfile(in: "Genshin Impact", standalone: true) { _ in
                "Version REG_SZ win10"
            }
            fatalError("A failed Windows profile change must not be silently accepted")
        } catch is SetupError {}
    }

    static func checkMouseRecovery() async throws {
        let space = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: space) }
        do {
            try await MouseRecovery.prepare(space) { _ in throw SetupError("Unavailable") }
            preconditionFailure("Failed setup must remain retryable")
        } catch {}
        var added = Set<String>()
        try await MouseRecovery.prepare(space) { args in
            let key = args[2]
            precondition(args[0] == "reg" && args[3...4] == ["/v", "GrabPointer"])
            if args[1] == "query" {
                if key.contains("steam.exe") { return "GrabPointer REG_SZ Y" }
                throw SetupError("Missing")
            }
            precondition(args[1] == "add" && args.suffix(5) == ["/t", "REG_SZ", "/d", "N", "/f"])
            added.insert(key)
            return ""
        }
        let expected = ["steamwebhelper.exe", "epicgameslauncher.exe", "epicwebhelper.exe"]
        precondition(added == Set(expected.map { "HKCU\\Software\\Wine\\AppDefaults\\\($0)\\X11 Driver" }))
        try await MouseRecovery.prepare(space) { _ in preconditionFailure("Repeated setup") }
    }

    static func checkCompatibility() throws {
        let decoder = JSONDecoder()
        let search = Data(#"{"ref":"igdb-1","name":"Draw + Play","coverImage":"https://bad.test/a.jpg"}"#.utf8)
        let match = try decoder.decode(Compatibility.Game.self, from: search)
        precondition(match.id == "igdb-1" && match.cover == nil && match.rating == nil)
        let url = Compatibility.url("https://macgamingdb.app", ["query": "A+B & 2"])
        precondition(url.absoluteString.hasSuffix("query=A%2BB%20%26%202"))
        let response = Data("""
        {"game":{"id":"100","name":"Test","slug":"test"},
        "reviews":[
          {"id":"a","chipset":"M4","chipsetVariant":"BASE","performance":"GOOD","playMethod":"OTHER","translationLayer":"DXMT","fps":49.5},
          {"id":"b","chipset":"M4","chipsetVariant":"MAX","performance":"EXCELLENT","playMethod":"NATIVE","translationLayer":"NONE","fps":null}
        ]}
        """.utf8)
        let result = try decoder.decode(Compatibility.Details.self, from: response)
        let votes = try decoder.decode(Compatibility.Details.self, from: Data("""
        {"game":{"id":"1","name":"Test"},"reviews":[
        {"id":"1","chipset":"M4","chipsetVariant":"BASE","performance":"GOOD","playMethod":"WINE","translationLayer":"DXVK"},
        {"id":"2","chipset":"M5","chipsetVariant":"MAX","performance":"GOOD","playMethod":"WINE","translationLayer":"D3D_METAL"},
        {"id":"3","chipset":"M5","chipsetVariant":"MAX","performance":"GOOD","playMethod":"WINE","translationLayer":"D3D_METAL"}]}
        """.utf8))
        func suggest(_ launcher: Launcher?, _ chip: String, _ layers: [GraphicsLayer] = GraphicsLayer.allCases) -> SetupPlan? {
            SetupPlan.suggested(for: launcher, details: votes, chip: chip, engines: [.sikarugir, .stable], layers: layers)
        }
        precondition(suggest(.steam, "M4")?.graphics == .dxvk)
        precondition(suggest(.steam, "M5 Max")?.graphics == .d3dMetal)
        precondition(suggest(.steam, "M2")?.graphics == .d3dMetal)
        precondition(suggest(.steam, "M5 Max", [.standard, .dxmt])?.graphics == .dxmt)
        precondition(suggest(.epic, "M4")?.graphics == .dxvk)
        precondition(suggest(nil, "M4")?.engine == .stable)
        precondition(SetupPlan.suggested(for: .steam, details: votes, engines: []) == nil)
        precondition(SetupPlan.suggested(for: .steam, details: votes, engines: [.stable])?.graphics == .standard)
        precondition(result.game.page.absoluteString == "https://macgamingdb.app/games/test")
        precondition(result.filtered(chip: "M4", method: "", layer: "DXMT").first?.fps == 49.5)
        precondition(result.filtered(chip: "M4 Max", method: "Native", layer: "").count == 1)
        precondition(result.filtered(chip: "M4 Max", method: "", layer: "DXMT").isEmpty)
        precondition(result.reviews.last?.layer == nil && result.reviews.last?.fps == nil)
    }

    static func checkDX12() throws {
        func product(_ requirements: String) throws -> GameStores.SteamProduct.Product {
            try JSONDecoder().decode(GameStores.SteamProduct.Product.self,
                from: Data("{\"pc_requirements\":\(requirements)}".utf8))
        }
        let dx12 = try product(#"{"minimum":"<li><strong>DirectX:</strong> Version 12<br></li>"}"#)
        let dx11 = try product(#"{"minimum":"DirectX: Version 11","recommended":"DirectX: Version 12"}"#)
        let optional = try product(#"{"minimum":"DirectX: Version 12 or 11"}"#)
        let empty = try product("[]")
        precondition(dx12.needsDX12 && !dx11.needsDX12 && !optional.needsDX12 && !empty.needsDX12)
        precondition(DirectX12.requires("Hogwarts Legacy™") && DirectX12.requires("HogwartsLegacy"))
        precondition(DirectX12.requires("Localized title", steamID: 990080))
        precondition(!DirectX12.requires("Hogwarts Legacy Soundtrack"))
        let name = "VintideTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: name)!
        defer { prefs.removePersistentDomain(forName: name) }
        DirectX12.remember(true, id: 42, defaults: prefs)
        precondition(DirectX12.requires("Game", steamID: 42, defaults: prefs))
        DirectX12.remember(false, id: 42, defaults: prefs)
        precondition(!DirectX12.requires("Game", steamID: 42, defaults: prefs))
        for store: Launcher? in [.steam, .epic, nil] {
            let plan = SetupPlan.suggested(for: store, details: nil, needsDX12: true,
                engines: [.sikarugir, .stable], layers: [.dxmt, .d3dMetal])
            precondition(plan?.engine == .sikarugir && plan?.graphics == .d3dMetal)
        }
        let unavailable = SetupPlan.suggested(for: .steam, details: nil, needsDX12: true,
            engines: [.sikarugir], layers: [.dxmt])
        precondition(unavailable?.graphics != .d3dMetal)
    }

    static func checkStores() throws {
        let decoder = JSONDecoder()
        let fixture = Data("""
        {"game":{"id":"catalog-id","name":"Example","sourceLinks":[{"source":"steam","externalId":"42"}]},
        "reviews":[
          {"id":"1","chipset":"M4","chipsetVariant":"BASE","performance":"EXCELLENT","playMethod":"PARALLELS","translationLayer":"DXVK"},
          {"id":"2","chipset":"M4","chipsetVariant":"BASE","performance":"GOOD","playMethod":"NATIVE"},
          {"id":"3","chipset":"M4","chipsetVariant":"BASE","performance":"UNPLAYABLE","playMethod":"WINE"},
          {"id":"4","chipset":"M4","chipsetVariant":"BASE","performance":"BARELY_PLAYABLE","playMethod":"OTHER","translationLayer":"DXMT"}
        ]}
        """.utf8)
        let detail = try decoder.decode(Compatibility.Details.self, from: fixture)
        precondition(detail.wineCount == 0 && detail.wineReports == 2 && detail.nativePlayable && detail.virtualPlayable)
        let playable = String(decoding: fixture, as: UTF8.self).replacingOccurrences(of: "UNPLAYABLE", with: "PLAYABLE")
        let confirmed = try decoder.decode(Compatibility.Details.self, from: Data(playable.utf8))
        precondition(confirmed.wineCount == 1)
        var stores = GameStores(steamID: detail.game.steamID)
        precondition(stores.steam?.absoluteString == "https://store.steampowered.com/app/42/")
        let mapped = Data(#"{"results":{"bindings":[{"epic":{"value":"test-game"},"gog":{"value":"game/test_game"}}]}}"#.utf8)
        stores.listings = try decoder.decode(GameStores.StoreMap.self, from: mapped)
        precondition(stores.epic?.path == "/p/test-game" && stores.gog?.path == "/en/game/test_game")
        stores.product = try decoder.decode(GameStores.SteamProduct.Product.self,
            from: Data(#"{"drm_notice":"EA app required","website":"https://www.ea.com/games/test"}"#.utf8))
        precondition(stores.needsEA && stores.ea?.host == "www.ea.com")
        let malicious = Data(#"{"results":{"bindings":[{"epic":{"value":"../bad"},"gog":{"value":"game/x?bad"}}]}}"#.utf8)
        stores.listings = try decoder.decode(GameStores.StoreMap.self, from: malicious)
        precondition(stores.epic == nil && stores.gog == nil)
        let unknown = try decoder.decode(Compatibility.Game.self, from: Data(#"{"source":"igdb","ref":"42","name":"Test"}"#.utf8))
        precondition(unknown.steamID == nil)
    }

    @MainActor static func checkAppUpdates() async throws {
        let name = "VintideTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let hotfix = AppRelease(tag_name: "v0.8.3", draft: false, prerelease: false)
        let upgrade = try hotfix.newerVersion(than: "0.8.2")
        precondition(upgrade == "0.8.3")
        let newer = AppRelease(tag_name: "v0.10.0", draft: false, prerelease: false)
        let same = try newer.newerVersion(than: "0.10.0")
        let older = try newer.newerVersion(than: "1.0.0")
        precondition(same == nil && older == nil)
        for release in [AppRelease(tag_name: "v1.0.0", draft: true, prerelease: false),
                        AppRelease(tag_name: "v1.0.0", draft: false, prerelease: true),
                        AppRelease(tag_name: "v1.0.0/path", draft: false, prerelease: false)] {
            do {
                _ = try release.newerVersion(than: "0.7.0")
                fatalError("Invalid update")
            } catch {}
        }
        var count = 0
        let updates = AppUpdates(defaults: defaults, installed: "0.7.0") { count += 1; return newer }
        defaults.set(false, forKey: AppUpdates.automaticKey)
        await updates.check(automatic: true)
        precondition(count == 0)
        await updates.check()
        precondition(count == 1 && updates.status == .available("0.10.0"))
        defaults.set(true, forKey: AppUpdates.automaticKey)
        let reopened = AppUpdates(defaults: defaults, installed: "0.7.0") { count += 1; return newer }
        await reopened.check(automatic: true)
        precondition(count == 1 && reopened.status == .available("0.10.0"))
        defaults.set(Date(timeIntervalSinceNow: -86500), forKey: "lastAppUpdateCheck")
        await reopened.check(automatic: true)
        precondition(count == 2)
        let offline = AppUpdates(defaults: defaults) { throw URLError(.notConnectedToInternet) }
        await offline.check()
        precondition(offline.status == .failed)
        precondition(AppLanguage.choices.count == 10 && AppLanguage.locale("es").identifier == "es")
    }

    static func checkEpicAchievements() throws {
        let badges = try EpicAchievements.badges(from: Data(#"""
        {"data":{"Achievement":{"productAchievementsRecordBySandbox":{"achievements":[
          {"achievement":{"name":"ONE","hidden":true,"XP":10,"lockedIconLink":"https://shared-static-prod.epicgames.com/a"}},
          {"achievement":{"name":"TWO","XP":15,"lockedIconLink":"https://example.com/a"}}
        ]}}}}
        """#.utf8))
        precondition(badges.count == 2 && badges[0].XP == 10)
        precondition(badges.allSatisfy { $0.icon(unlocked: false) == nil })
        let empty = try EpicAchievements.badges(from: Data(#"{"data":{"Achievement":{"productAchievementsRecordBySandbox":{"achievements":null}}}}"#.utf8))
        precondition(empty.isEmpty)
        let missing = try EpicAchievements.unlocks(from: Data(#"{"data":{"PlayerAchievement":{"playerAchievementGameRecordsBySandbox":{"records":null}}}}"#.utf8))
        precondition(missing == nil)
        let zero = try EpicAchievements.unlocks(from: Data(#"""
        {"data":{"PlayerAchievement":{"playerAchievementGameRecordsBySandbox":{"records":[
          {"totalUnlocked":0,"playerAchievements":[]}
        ]}}}}
        """#.utf8))
        precondition(zero?.isEmpty == true)
        let progress = try EpicAchievements.unlocks(from: Data(#"""
        {"data":{"PlayerAchievement":{"playerAchievementGameRecordsBySandbox":{"records":[
          {"totalUnlocked":1,"playerAchievements":[{"playerAchievement":{"achievementName":"ONE","unlocked":true}}]}
        ]}}}}
        """#.utf8))
        precondition(progress?["ONE"]?.unlocked == true && progress?["TWO"] == nil)
        let mixed = ["one": EpicAchievements.Unlock(achievementName: "one", unlocked: true),
                     "RETIRED": EpicAchievements.Unlock(achievementName: "RETIRED", unlocked: true)]
        let matched = EpicAchievements.match(mixed, to: badges)
        precondition(matched.count == 1 && matched["ONE"] != nil && matched["TWO"] == nil)
        let ambiguous = try EpicAchievements.badges(from: Data(#"""
        {"data":{"Achievement":{"productAchievementsRecordBySandbox":{"achievements":[
          {"achievement":{"name":"ONE","hidden":true}},{"achievement":{"name":"One","hidden":true}}
        ]}}}}
        """#.utf8))
        precondition(EpicAchievements.match(mixed, to: ambiguous).isEmpty)
        do {
            _ = try EpicAchievements.badges(from: Data(#"{"errors":[{}],"data":null}"#.utf8))
            fatalError("API failure treated as a game without achievements")
        } catch {}
    }

    static func checkEpicLibrary() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let wine = root.appending(path: "bin/wine").path
        let modules = root.appending(path: "lib/wine/x86_64-windows")
        precondition(!GenshinCompatibility.missingLoader(wine: wine))
        try fm.createDirectory(at: modules, withIntermediateDirectories: true)
        try Data().write(to: modules.appending(path: "ntoskrnl.exe"))
        precondition(GenshinCompatibility.missingLoader(wine: wine))
        try Data().write(to: modules.appending(path: "wdfldr.sys"))
        precondition(!GenshinCompatibility.missingLoader(wine: wine))
        let prefix = root.appending(component: EpicLibrary.space)
        try fm.createDirectory(at: prefix.appending(path: "drive_c"), withIntermediateDirectories: true)
        try Data().write(to: prefix.appending(path: ".vintide"))
        // Exercise the real process and pipe handling without an account or network.
        let mock = root.appending(component: "test-helper")
        let script = #"""
        #!/bin/sh
        set -eu
        if test "$1" = verify || test "$1" = install || test "$1" = check-startup || test "$2" = --json; then
            test -z "${LEGENDARY_CONFIG_PATH:-}"
        else
            test . -ef "$LEGENDARY_CONFIG_PATH"
        fi
        case "$1 $2" in
          "auth --disable-webview")
            test "$#" = 2
            read -r code
            test "$code" = 0123456789abcdef0123456789abcdef
            echo '{}' > user.json ;;
          "list --platform")
            test -f user.json
            echo '[{"app_name":"Game-123","app_title":"My Game"}]' ;;
          "info --json")
            echo '{"manifest":{"disk_size":150000000000,"download_size":140000000000}}' ;;
          "verify "*/"Vintide Genshin")
            test "$3" = --json
            echo 'Progress: 100.00%' >&2
            echo 2 ;;
          "check-startup "*/"Vintide Genshin")
            test -f "$2/GenshinImpact.exe"
            test ! -f fail-check ;;
          "install "*/"Vintide Genshin")
            mkdir -p "$2"
            if test -f fail-direct; then exit 1; fi
            touch "$2/GenshinImpact.exe" ;;
          "info Game-123")
            test "$3 $4 $5" = "--platform Windows --json"
            echo '{"manifest":{"disk_size":4152664112,"download_size":3826987206}}' ;;
          "-y install")
            test "$3" = Game-123
            test "$7/$9" = "$(dirname "$(dirname "$7")")/drive_c/Vintide Games/Game-123"
            if test -f simulate-cancel; then
              trap '' INT
              touch tmp/Game-123.resume
              sleep 15 &
              echo '= Progress: 12.00%' >&2
              wait
              exit 1
            fi
            mkdir -p "$7/$9/bin"
            touch "$7/$9/bin/Test.exe"
            echo 'Download size: 100.00 MiB (Compression savings: 61.0%)' >&2
            echo '= Progress: 42.61% (55/129)' >&2
            echo ' - Downloaded: 40.00 MiB, Written: 63.00 MiB' >&2
            printf ' + Download\t- 7.50 MiB/s (raw) / 11.20 MiB/s (decompressed)\n' >&2
            printf '{"Game-123":{"app_name":"Game-123","title":"My Game","install_path":"%s","executable":"bin/Test.exe","platform":"Windows"}}' "$7/$9" > installed.json ;;
          "-y uninstall")
            test "$3" = Game-123
            test "$4" = --keep-files
            test "$5" = --skip-uninstaller
            if test ! -f locked; then echo '{}' > installed.json; fi ;;
          "launch Game-123")
            test "$3" = --wine && test "$4" = "/test engine/wine" || exit 1
            test "$5" = --wine-prefix
            test -f "$6/drive_c/Vintide Games/Game-123/bin/Test.exe" ;;
          "auth --delete") rm user.json ;;
          *) exit 1 ;;
        esac
        """#
        try script.write(to: mock, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
        let library = try EpicLibrary(root: root, home: root, publisherTool: mock, helper: { mock })
        try fm.createDirectory(at: library.profile, withIntermediateDirectories: true)
        let direct = EpicLibrary.Game(app_name: EpicLibrary.genshinID, app_title: "Genshin Impact", metadata: nil)
        let review = try await library.installSize(direct)
        precondition(review?.download_size == 140000000000)
        let fail = library.profile.appending(component: "fail-direct")
        try Data().write(to: fail)
        do {
            try await library.install(direct) { _ in }
            fatalError("Incomplete publisher download marked playable")
        } catch {}
        precondition(library.canResume(direct.id) && library.installed().isEmpty)
        try fm.removeItem(at: fail)
        try await library.install(direct) { _ in }
        precondition(!library.canResume(direct.id) && library.installed().first?.file.lastPathComponent == "GenshinImpact.exe")
        let directTrash = root.appending(component: "trash-direct")
        try await library.uninstall(direct.id) { path in
            try fm.moveItem(at: path, to: directTrash)
            return directTrash
        }
        precondition(library.installed().isEmpty && !library.canResume(direct.id))
        let soloName = EpicLibrary.genshinTitle
        let soloDir = root.appending(component: soloName)
        try fm.createDirectory(at: soloDir.appending(path: "drive_c"), withIntermediateDirectories: true)
        try Data().write(to: soloDir.appending(component: ".vintide"))
        let solo = try EpicLibrary(root: root, home: root, standaloneSpace: soloName, publisherTool: mock,
                                   helper: { fatalError("Standalone game requested Epic") })
        precondition(!solo.connected && solo.profile != library.profile && solo.spaceName == soloName)
        let standaloneSize = try await solo.installSize(direct)
        precondition(standaloneSize?.disk_size == 150000000000)
        try await solo.install(direct) { _ in }
        precondition(solo.installed().count == 1 && library.installed().isEmpty)
        precondition(solo.installed()[0].file.path.hasPrefix(solo.prefix.path + "/drive_c/"))
        let exe = solo.installed()[0].file
        try await solo.checkGenshin(exe)
        let differences = try await solo.verifyGenshin { value in precondition(value.percent == 100) }
        precondition(differences == 2 && solo.installed().count == 1)
        try Data().write(to: soloDir.appending(path: "fail-check"))
        do {
            try await solo.checkGenshin(exe)
            fatalError("Accepted a failed startup check")
        } catch is SetupError {}
        precondition(solo.installed().count == 1 && !solo.canResume(direct.id))
        try await solo.uninstall(direct.id) { path in
            let trash = root.appending(component: "solo-trash")
            try fm.moveItem(at: path, to: trash)
            return trash
        }
        precondition(solo.installed().isEmpty && !solo.hasDirectDownload)
        let art = try JSONDecoder().decode(EpicLibrary.Game.self, from: Data(#"""
        {"app_name":"Example","app_title":"Game","metadata":{"keyImages":[
            {"type":"Thumbnail","url":"https://cdn1.epicgames.com/other.jpg"},
            {"type":"DieselGameBoxTall","url":"https://cdn1.epicgames.com.invalid/game.jpg"},
            {"type":"DieselGameBoxTall","url":"https://cdn1.epicgames.com/cover.jpg"}]}}
        """#.utf8))
        precondition(art.cover?.host == "cdn1.epicgames.com" && art.cover?.path == "/cover.jpg")
        let id = "Game-123"
        let game = try library.folder(id)
        precondition(!library.needsSetup && !library.canResume(id))
        try Data().write(to: library.pendingSetup)
        precondition(library.needsSetup)
        try fm.removeItem(at: library.pendingSetup)
        let tmp = library.profile.appending(path: "tmp")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let marker = tmp.appending(component: id + ".resume")
        try Data().write(to: marker)
        precondition(library.canResume(id) && !library.canResume("../" + id))
        try fm.removeItem(at: marker)
        try await library.signIn("0123456789abcdef0123456789abcdef")
        precondition(library.connected)
        let owned = try await library.list()
        precondition(owned.count == 1 && owned[0].id == id)
        let size = try await library.installSize(owned[0])
        precondition(size?.disk_size == 4152664112 && size?.download_size == 3826987206)
        precondition(size?.needsSpace(available: 4000000000, reusingFiles: false) == true)
        precondition(size?.needsSpace(available: 4000000000, reusingFiles: true) == false)
        precondition(EpicLibrary.InstallSize.parse(Data(#"{"manifest":null}"#.utf8)) == nil)
        precondition(!fm.fileExists(atPath: game.path))
        actor Capture {
            var latest = EpicLibrary.Transfer()
            func record(_ value: EpicLibrary.Transfer) { latest = value }
        }
        let flag = library.profile.appending(component: "simulate-cancel")
        try Data().write(to: flag)
        let cancelProgress = Capture()
        let canceledTask = Task {
            try await library.install(owned[0]) { await cancelProgress.record($0) }
        }
        for _ in 0..<100 {
            if await cancelProgress.latest.percent != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let observed = await cancelProgress.latest
        precondition(observed.percent == 12)
        let start = Date()
        canceledTask.cancel()
        do {
            try await canceledTask.value
            fatalError("Canceled download succeeded")
        } catch is CancellationError {}
        precondition(Date().timeIntervalSince(start) < 8 && library.canResume(id))
        try fm.removeItem(at: flag)
        try fm.removeItem(at: marker)
        let capture = Capture()
        try await library.install(owned[0]) { await capture.record($0) }
        let latest = await capture.latest
        precondition(latest == EpicLibrary.Transfer(percent: 42.61, downloadedMiB: 40, totalMiB: 100, speedMiB: 7.5))
        precondition(latest.details.contains("MB/s") && latest.details.contains(" / "))
        guard let installed = library.installed().first else { fatalError("Missing game") }
        try await library.launch(installed, wine: "/test engine/wine")
        let trash = root.appending(component: "test-trash")
        func moveGame(_ path: URL) throws -> URL? {
            precondition(path.path == game.path)
            try fm.moveItem(at: path, to: trash)
            return trash
        }
        let lock = library.profile.appending(component: "locked")
        try Data().write(to: lock)
        try Data().write(to: marker)
        do {
            try await library.uninstall(id, trash: moveGame)
            fatalError("Unchanged helper records must roll back the move")
        } catch {}
        precondition(library.installed().count == 1 && library.canResume(id))
        try fm.removeItem(at: lock)
        try await library.uninstall(id, trash: moveGame)
        precondition(!library.canResume(id) && library.installed().isEmpty && fm.fileExists(atPath: trash.path))
        try fm.moveItem(at: trash, to: game)
        try Data().write(to: marker)
        try await library.uninstall(id, trash: moveGame)
        precondition(!library.canResume(id) && !fm.fileExists(atPath: game.path))
        try fm.moveItem(at: trash, to: game)
        try await library.disconnect()
        precondition(!library.connected)
        let executable = game.appending(path: "bin/Test.exe")
        try Data().write(to: executable)
        for invalid in ["", "..", "../Other", "/tmp", "-y", "Name\n", "a\\b"] {
            precondition(!EpicLibrary.valid(invalid))
        }
        let args = try library.installArguments(id)
        precondition(args.contains("Windows") && args.contains(library.games.path) && args.contains("--skip-dlcs"))
        precondition(!args.contains("--force"))
        let fixture = [id: ["app_name": id, "title": "My Game", "install_path": game.path,
                           "executable": "bin\\Test.exe", "platform": "Windows"]]
        try JSONSerialization.data(withJSONObject: fixture).write(to: library.profile.appending(path: "installed.json"))
        precondition(library.installed().first?.epicID == id)
        try fm.removeItem(at: executable)
        try fm.createSymbolicLink(at: executable, withDestinationURL: prefix.appending(path: ".vintide"))
        precondition(library.installed().isEmpty)
        try fm.createSymbolicLink(at: library.games.appending(component: "Redirect"), withDestinationURL: root)
        precondition((try? library.installArguments("Redirect")) == nil)
        var redirected = fixture
        redirected[id]?["install_path"] = root.path
        try JSONSerialization.data(withJSONObject: redirected).write(to: library.profile.appending(path: "installed.json"))
        precondition((try? library.installArguments(id)) == nil)
        let sample = "0123456789abcdef0123456789abcdef"
        precondition(EpicLibrary.code("{\"authorizationCode\":\"\(sample)\"}") == sample)
        precondition(EpicLibrary.code("wrong\ncode") == nil)
        var transfer = EpicLibrary.Transfer()
        transfer.read("Download size: 2048.00 MiB (Compression savings: 60.0%)")
        transfer.read("Progress: 111%")
        transfer.read(" + Disk - 17.7 MiB/s (write)")
        precondition(transfer.percent == nil && transfer.speedMiB == nil && transfer.details.contains("GB"))
        transfer.read(" + Download - 0.00 MiB/s (raw)")
        precondition(transfer.speedMiB == 0)
    }

    static func checkLibrary() throws {
        let drive = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: drive) }
        func put(_ path: String, _ contents: String = "") throws -> URL {
            let url = drive.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
            return url
        }
        let steam = try put("Program Files/Steam/steam.exe")
        let game = try put("Program Files/Steam/steamapps/common/Test Game/Test Game.exe")
        let helper = try put("Program Files/Steam/bin/helper.exe")
        let standalone = try put("Program Files/Studio/Draw.exe")
        let epic = try put("Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
        let engine = try put("Program Files/Epic Games/Launcher/Engine/Binaries/Win64/EpicGamesLauncher.exe")
        let service = try put("Program Files/Epic Games/Epic Online Services/EpicOnlineServicesUIHelper.exe")
        let other = try put("Program Files/Epic Games/Town/Town.exe")
        let manifests = "ProgramData/Epic/EpicGamesLauncher/Data/Manifests/"
        _ = try put(manifests + "town.item", #"{"DisplayName":"Town","InstallLocation":"C:\\Program Files\\Epic Games\\Town","LaunchExecutable":"Town.exe"}"#)
        let metadata = """
        "appid" "42"
        "name" "Test Game"
        "installdir" "Test Game"
        "StateFlags" "4"
        """
        let folder = "Program Files/Steam/steamapps/"
        _ = try put(folder + "appmanifest_42.acf", metadata)
        _ = try put(folder + "appmanifest_45.acf", metadata.replacingOccurrences(of: "42", with: "45").replacingOccurrences(of: "\"4\"", with: "\"2\""))
        _ = try put(folder + "appmanifest_46.acf", metadata.replacingOccurrences(of: "42", with: "-bad"))
        let paths = [steam, game, helper, standalone, engine, service, epic, other].map(\.path).joined(separator: "\n")
        let apps = AppLibrary.installed(paths, drive: drive)
        precondition(apps.map(\.title) == ["Draw", "Steam", "Test Game", "Town"])
        precondition(apps[0].command(in: "A") == ["run", "A", standalone.path])
        precondition(apps[3].file == epic)
        precondition(apps[2].icon == game)
        precondition(apps[2].command(in: "A") == ["run", "A", steam.path, "-applaunch", "42"])
        let mesa = LibraryApp(title: "Black Mesa", icon: nil, file: steam,
                              launcher: .steam, arguments: ["-applaunch", "362890"])
        precondition(mesa.command(in: "A") == ["run", "A", steam.path, "-applaunch", "362890",
                                                "-oldgameui", "+m_rawinput", "1", "+m_filter", "0"])
        precondition(apps[1].command(in: "A") == ["run", "A", steam.path])
        precondition(apps[3].command(in: "B") == ["exec", "B", "start",
            "com.epicgames.launcher://apps/C%3A%2FProgram%20Files%2FEpic%20Games%2FTown?action=launch&silent=true"])
    }

    static func checkSpaceFiles() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let space = root.appending(path: "Test Space")
        let folder = space.appending(path: "drive_c/Game")
        let redist = folder.appending(path: "_CommonRedist/DirectX/Jun2010")
        try fm.createDirectory(at: redist, withIntermediateDirectories: true)
        try Data().write(to: space.appending(path: ".vintide"))
        let second = root.appending(path: "Second")
        try fm.createDirectory(at: second.appending(path: "drive_c"), withIntermediateDirectories: true)
        try Data().write(to: second.appending(path: ".vintide"))
        try SpaceEngine.save(.alloy, for: "Test Space", under: root)
        precondition(SpaceEngine.choice("Test Space", under: root) == .alloy)
        let steamExe = space.appending(path: "drive_c/Program Files (x86)/Steam/steam.exe")
        let megabonkDll = steamExe.deletingLastPathComponent().appending(path: "steamapps/common/Megabonk/d3d11.dll")
        try fm.createDirectory(at: megabonkDll.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dllBytes = Data("megabonk-helper".utf8)
        try dllBytes.write(to: megabonkDll)
        let megabonk = LibraryApp(title: "Megabonk", icon: nil, file: steamExe,
                                  launcher: .steam, arguments: ["-applaunch", "3405340"])
        precondition(megabonk.command(in: "Test Space", under: root) == ["run", "Test Space", steamExe.path, "-applaunch", "3405340"])
        let receipt = space.appending(path: ".vintide-megabonk")
        let digest = SHA256.hash(data: dllBytes).map { String(format: "%02x", $0) }.joined() + "\n"
        try Data(digest.utf8).write(to: receipt)
        precondition(megabonk.command(in: "Test Space", under: root) == ["run", "Test Space", steamExe.path, "-applaunch", "3405340", "-force-d3d12"])
        try fm.removeItem(at: receipt)
        precondition(megabonk.command(in: "Test Space", under: root) == ["run", "Test Space", steamExe.path, "-applaunch", "3405340"])
        let guardMarker = space.appending(path: ".vintide-genshin")
        try Data().write(to: guardMarker)
        precondition(SpaceEngine.choice("Test Space", under: root) == nil)
        precondition((try? SpaceEngine.save(.alloy, for: "Test Space", under: root)) == nil)
        try fm.removeItem(at: guardMarker)
        try SpaceEngine.save(.stable, for: "Test Space", under: root)
        try SpaceEngine.save(.sikarugir, for: "Second", under: root)
        precondition(SpaceEngine.choice("Test Space", under: root) == .stable)
        try SpaceEngine.save(nil, for: "Test Space", under: root)
        precondition(SpaceEngine.choice("Test Space", under: root) == nil)
        precondition(SpaceEngine.choice("Second", under: root) == .sikarugir)
        try Data("/tmp/arbitrary".utf8).write(to: space.appending(path: ".vintide-engine"))
        precondition(SpaceEngine.choice("Test Space", under: root) == nil)
        let launch = ["run", "Test Space", "game.exe"]
        precondition(GraphicsStore.layer(for: launch, under: root) == .standard)
        try Data().write(to: space.appending(path: ".vintide-metal"))
        precondition(GraphicsStore.layer(for: launch, under: root) == .dxmt)
        for layer in GraphicsLayer.allCases {
            try Data(layer.rawValue.utf8).write(to: space.appending(path: ".vintide-graphics"))
            precondition(GraphicsStore.layer(for: launch, under: root) == layer)
            precondition(GraphicsStore.layer(for: ["exec", "Test Space", "start"], under: root) == layer)
            precondition(GraphicsStore.layer(for: ["apps", "Test Space"], under: root) == .standard)
            precondition(GraphicsStore.layer(for: ["run", "Other", "game.exe"], under: root) == .standard)
        }
        try await GraphicsStore.set(.standard, for: "Test Space", under: root)
        var env = ["WINEDLLPATH_DXVK": "stale", "VK_DRIVER_FILES": "stale", "WINEDLLPATH_D3DMETAL": "stale"]
        try GraphicsStore.configure(&env, args: launch, under: root)
        precondition(env["WINEDLLPATH_DXVK"] == nil && env["VK_DRIVER_FILES"] == nil && env["WINEDLLPATH_D3DMETAL"] == nil)
        precondition(env["VINTIDE_WINE"] == Engine.sikarugir.path)
        var boot = [String: String]()
        let create = ["create", "Test Space"]
        try GraphicsStore.configure(&boot, args: create, under: root)
        precondition(boot["WINEESYNC"] == nil)
        try GraphicsStore.configure(&boot, args: create, under: root, creatingGenshin: true)
        precondition(boot["WINEESYNC"] == "1")
        let marker = space.appending(path: ".vintide-genshin")
        precondition((try? GenshinARM.home(for: "Test Space", under: root)) == nil)
        try Data().write(to: marker)
        let armHome = try GenshinARM.home(for: "Test Space", under: root)
        precondition(armHome.deletingLastPathComponent().path == space.path)
        precondition(!GenshinARM.ready(in: root))
        try fm.createSymbolicLink(at: armHome, withDestinationURL: root)
        precondition((try? GenshinARM.home(for: "Test Space", under: root)) == nil)
        try fm.removeItem(at: armHome)
        try GraphicsStore.configure(&env, args: launch, under: root)
        precondition(env["WINEESYNC"] == boot["WINEESYNC"])
        try fm.removeItem(at: marker)
        let checked = try SpaceStorage.checkedSpace("Test Space", under: root)
        precondition(checked.path == space.path)
        try fm.createSymbolicLink(at: root.appending(path: "Link"), withDestinationURL: space)
        for invalid in ["..", "Test Space/drive_c", "Link", "missing"] {
            precondition((try? SpaceStorage.checkedSpace(invalid, under: root)) == nil)
        }
        try Data().write(to: redist.appending(path: "DXSETUP.EXE"))
        for name in ["Game.exe", "steam.exe", "EpicGamesLauncher.exe", "vc_redist.x64.exe", "OtherSetup.exe", "Game.msi"] {
            try Data().write(to: folder.appending(path: name))
        }
        try fm.createSymbolicLink(at: folder.appending(path: "redist"), withDestinationURL: redist)
        try fm.createSymbolicLink(at: folder.appending(path: "vcredist_x86.exe"), withDestinationURL: folder.appending(path: "OtherSetup.exe"))
        let matches = try NearbyInstaller.scan(beside: folder.appending(path: "Game.exe"))
        precondition(Set(matches.map(\.relativePath)) == ["vc_redist.x64.exe", "_CommonRedist/DirectX/Jun2010/DXSETUP.EXE"])
        for name in ["steam.exe", "EpicGamesLauncher.exe", "vc_redist.x64.exe", "Game.msi"] {
            let skipped = try NearbyInstaller.scan(beside: folder.appending(path: name))
            precondition(skipped.isEmpty)
        }
    }
}
