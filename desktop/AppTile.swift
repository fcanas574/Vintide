import SwiftUI

private actor AppIcons {
    static let shared = AppIcons()
    private let cache = NSCache<NSString, NSData>()

    func load(_ file: URL) -> Data? {
        guard !Task.isCancelled, let cli = Bundle.main.url(forResource: "vintide", withExtension: nil) else { return nil }
        let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(file.path):\(date?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached as Data }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = cli
        process.arguments = ["icon", file.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !bytes.isEmpty else { return nil }
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.setObject(bytes as NSData, forKey: key, cost: bytes.count)
        return bytes
    }
}

struct AppTile: View {
    @Environment(\.locale) private var locale
    let app: LibraryApp
    let checkCompatibility: () -> Void
    let remove: (() -> Void)?
    let launch: () -> Void
    @State private var icon: NSImage?
    @State private var hovering = false

    var body: some View {
        Button(action: launch) {
            VStack(spacing: 7) {
                Group {
                    if let icon {
                        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                    } else {
                        RoundedRectangle(cornerRadius: 19).fill(.teal.gradient)
                            .overlay(Text(String(app.title.prefix(1))).font(.largeTitle.bold()).foregroundStyle(.white))
                    }
                }
                .frame(width: 78, height: 78)
                .shadow(color: .black.opacity(0.16), radius: 5, y: 3)
                .scaleEffect(hovering ? 1.06 : 1)
                .padding(.bottom, 6)
                Text(app.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                if let launcher = app.service {
                    Label(localized("Play via %@", launcher), systemImage: "play.fill")
                        .font(.caption).foregroundStyle(hovering ? Color.accentColor : .secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 149, alignment: .top)
            .padding(.top, 17).padding(.horizontal, 6)
            .background(.primary.opacity(hovering ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help(app.service.map { localized("Play %@ through %@", app.title, $0) } ?? localized("Open %@", app.title))
        .contextMenu {
            Button(app.launcher == nil ? localized("Open") : localized("Play"), action: launch)
            Button("Check compatibility…", action: checkCompatibility)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.icon ?? app.file]) }
            if let remove {
                Divider()
                Button(role: .destructive, action: remove) { Label("Uninstall game…", systemImage: "trash") }
            }
        }
        .task(id: app.icon) {
            icon = nil
            if let file = app.icon, let data = await AppIcons.shared.load(file), !Task.isCancelled {
                icon = NSImage(data: data)
            }
        }
    }
}
