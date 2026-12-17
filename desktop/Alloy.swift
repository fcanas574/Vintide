import Foundation
import CryptoKit
import Combine

// A channel revision identifies a tested package, including upstream repacks
// that keep the same marketing version. Never execute an upstream "latest" URL.
struct Alloy: Codable, Equatable, Sendable {
    let schema: Int
    let revision: Int
    let id: String
    let sha256: String
    let bytes: Int
    let minimumMacOS: Int
    let minimumMinor: Int

    static let baseline = Alloy(schema: 1, revision: 1, id: "dxmt-dx12-3.0.1-cx26.3-1",
        sha256: "ca3040987fbee224fc32a6ac15e51b3e2fc1d667860ac7fb91c1c805fb4c48ec",
        bytes: 248343832, minimumMacOS: 26, minimumMinor: 2)
    var folder: String { "alloy-" + id }
    var title: String { "Alloy " + id.replacingOccurrences(of: "dxmt-dx12-", with: "") }
    var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    var url: URL {
        URL(string: "https://github.com/FlakeIdea/alloy-engine/releases/download/engine-\(id)/\(folder).tar.xz")!
    }
    var directory: URL { Engine.root.appending(component: folder) }
    var path: String { directory.appending(path: "wine/bin/wine").path }
    static func permitted(_ space: String?, under root: URL = SpaceStorage.root) -> Bool {
        guard let space, !space.lowercased().hasPrefix("genshin impact") else { return false }
        return !FileManager.default.fileExists(atPath: root.appending(component: space)
            .appending(component: ".vintide-genshin").path)
    }

    static func verified(_ data: Data, signature: Data, key: Data, macOS: OperatingSystemVersion) throws -> Alloy {
        let signer = try Curve25519.Signing.PublicKey(rawRepresentation: key)
        guard data.count < 4096, signer.isValidSignature(signature, for: data) else {
            throw URLError(.cannotDecodeContentData)
        }
        let item = try JSONDecoder().decode(Self.self, from: data)
        guard item.schema == 1, item.revision >= baseline.revision, item.minimumMinor >= 0,
              (item.minimumMacOS, item.minimumMinor) >= (26, 2),
              (item.minimumMacOS, item.minimumMinor) <= (macOS.majorVersion, macOS.minorVersion),
              (1...2_000_000_000).contains(item.bytes),
              item.id.range(of: #"\Adxmt-dx12-[0-9][a-z0-9.-]{1,60}\z"#, options: .regularExpression) != nil,
              item.sha256.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil,
              item.revision > baseline.revision || item == baseline else { throw URLError(.cannotParseResponse) }
        return item
    }

    // Keep signed receipts outside the Wine prefix. A space cannot supply a download URL.
    struct Receipt: Codable {
        let data: Data
        let signature: Data
        func verify() throws -> Alloy {
            guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                  let bytes = Data(base64Encoded: key) else { throw URLError(.cannotDecodeContentData) }
            return try Alloy.verified(data, signature: signature, key: bytes,
                macOS: ProcessInfo.processInfo.operatingSystemVersion)
        }
    }

    static var installed: [Alloy] {
        let receipts = UserDefaults.standard.array(forKey: "alloyReceipts") as? [Data] ?? []
        let other = receipts.compactMap { try? JSONDecoder().decode(Receipt.self, from: $0).verify() }
        return ([baseline] + other).filter { FileManager.default.isExecutableFile(atPath: $0.path) }
            .sorted { $0.revision > $1.revision }
    }
    static func isNew(_ next: Alloy, comparedTo versions: [Alloy]) throws -> Bool {
        guard next.revision > (versions.map(\.revision).max() ?? baseline.revision) else { return false }
        guard !versions.contains(where: { $0.id == next.id }) else { throw URLError(.cannotParseResponse) }
        return true
    }

    static var current: Alloy { installed.first ?? baseline }
    static func pinKey(_ space: String) -> String {
        "alloyPin." + SpaceStorage.root.standardizedFileURL.path + "/" + space
    }
    static func selected(_ space: String) -> Alloy {
        let id = UserDefaults.standard.string(forKey: pinKey(space))
        return selected(id: id, versions: installed)
    }

    static func selected(id: String?, versions: [Alloy]) -> Alloy {
        versions.first { $0.id == id } ?? versions.max { $0.revision < $1.revision } ?? baseline
    }

    func install(report: @escaping Engine.Report, local: URL? = nil, root: URL = Engine.root) async throws -> String {
        let files = FileManager.default
        let destination = root.appending(component: folder)
        let stage = root.appending(component: UUID().uuidString)
        if !files.fileExists(atPath: destination.path) {
            try files.createDirectory(at: stage, withIntermediateDirectories: true)
            defer { try? files.removeItem(at: stage) }
            try await Engine.alloy.unpack(url, digest: sha256, into: stage, report: report, local: local)
            let package = stage.appending(component: folder)
            try validate(package)
            try Task.checkCancellation()
            try files.moveItem(at: package, to: destination)
        } else {
            try validate(destination)
        }
        return destination.appending(path: "wine/bin/wine").path
    }

    private func validate(_ root: URL) throws {
        for file in ["x86_64-windows/d3d11.dll", "x86_64-windows/d3d12.dll", "x86_64-windows/dxgi.dll", "x86_64-unix/winemetal.so"] {
            guard FileManager.default.isReadableFile(atPath: root.appending(path: "wine/lib/wine/" + file).path)
            else { throw URLError(.cannotDecodeContentData) }
        }
        try Engine.alloy.checkWine(in: root)
    }
}

@MainActor final class AlloyUpdates: ObservableObject {
    static let automaticKey = "automaticAlloyUpdates"
    @Published private(set) var checking = false
    @Published private(set) var status = ""
    @Published private(set) var revision = 0
    private var pending: Alloy.Receipt? {
        get {
            guard let bytes = UserDefaults.standard.data(forKey: "pendingAlloyRelease"),
                  let receipt = try? JSONDecoder().decode(Alloy.Receipt.self, from: bytes),
                  let item = try? receipt.verify(), FileManager.default.isExecutableFile(atPath: item.path)
            else { return nil }
            return receipt
        }
        set {
            if let newValue {
                UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "pendingAlloyRelease")
            } else {
                UserDefaults.standard.removeObject(forKey: "pendingAlloyRelease")
            }
        }
    }
    var busy = false
    private let lastCheck = "lastAlloyCheck"
    private let fetchRelease: () async throws -> Alloy.Receipt

    init(fetchRelease: @escaping () async throws -> Alloy.Receipt = { try await AlloyUpdates.fetch() }) {
        self.fetchRelease = fetchRelease
    }

    private static let channel = URL(string: "https://raw.githubusercontent.com/fcanas574/Vintide/main/engines/")!

    static func fetch() async throws -> Alloy.Receipt {
        func read(_ name: String) async throws -> Data {
            let request = URLRequest(url: channel.appending(component: name),
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 4096 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            return data
        }
        let data = try await read("alloy.json")
        guard let signature = Data(base64Encoded: try await read("alloy.sig"), options: .ignoreUnknownCharacters)
        else { throw URLError(.cannotDecodeContentData) }
        return Alloy.Receipt(data: data, signature: signature)
    }

    func monitor() async {
        while !Task.isCancelled {
            let last = UserDefaults.standard.object(forKey: lastCheck) as? Date ?? .distantPast
            let due = !(0..<86400).contains(-last.timeIntervalSinceNow)
            if pending != nil || (due && !Alloy.installed.isEmpty) {
                await check()
            }
            do { try await Task.sleep(for: .seconds(pending == nil ? 3600 : 60)) } catch { return }
        }
    }

    func check() async {
        guard !checking, Engine.available.contains(.alloy), !Alloy.installed.isEmpty else { return }
        checking = true
        defer { checking = false }
        status = localized("Checking for updates…")
        do {
            let receipt: Alloy.Receipt
            if let pending { receipt = pending }
            else { receipt = try await fetchRelease() }
            let next = try receipt.verify()
            if try Alloy.isNew(next, comparedTo: Alloy.installed) {
                if pending == nil {
                    // Never treat a pre-existing directory as a verified download.
                    guard !FileManager.default.fileExists(atPath: next.directory.path) else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    status = localized("Downloading %@", next.title)
                    _ = try await next.install { _,_ in }
                }
                // Retry activation locally while games are open, without polling GitHub.
                pending = receipt
                guard !busy else { status = localized("Quit games to finish updating Alloy."); return }
                let spaces = FileManager.default.fileExists(atPath: SpaceStorage.root.path)
                    ? try FileManager.default.contentsOfDirectory(atPath: SpaceStorage.root.path) : []
                let installed = Alloy.installed
                for space in spaces where SpaceEngine.choice(space) == .alloy &&
                    !installed.contains(where: { $0.id == UserDefaults.standard.string(forKey: Alloy.pinKey(space)) }) {
                    try await SpaceEngine.requireIdle(space)
                }
                try Task.checkCancellation()
                guard !busy else { status = localized("Quit games to finish updating Alloy."); return }
                guard FileManager.default.isExecutableFile(atPath: next.path) else {
                    pending = nil
                    throw URLError(.fileDoesNotExist)
                }
                var saved = UserDefaults.standard.array(forKey: "alloyReceipts") as? [Data] ?? []
                saved.append(try JSONEncoder().encode(receipt))
                UserDefaults.standard.set(saved, forKey: "alloyReceipts")
                revision += 1
            }
            pending = nil
            status = Alloy.current.title
            UserDefaults.standard.set(Date(), forKey: lastCheck)
        } catch {
            status = error is SetupError ? error.localizedDescription : localized("Couldn’t check for updates. Try again later.")
        }
    }

    func select(_ item: Alloy?, space: String) async throws {
        guard !busy, SpaceEngine.choice(space) == .alloy else { return }
        try await SpaceEngine.requireIdle(space)
        guard !busy, SpaceEngine.choice(space) == .alloy else { return }
        try Engine.alloy.checkWine(in: (item ?? Alloy.current).directory)
        UserDefaults.standard.set(item?.id, forKey: Alloy.pinKey(space))
        revision += 1
    }
}
