import AppKit

enum MouseRecovery {
    static let launchers = ["steam.exe", "steamwebhelper.exe", "epicgameslauncher.exe", "epicwebhelper.exe"]

    // Wine's shared win32u reads the X11 Driver key even with the Mac driver.
    // Prevent a launcher from re-grabbing the pointer as the game disappears.
    static func prepare(_ space: URL, run: ([String]) async throws -> String) async throws {
        let marker = space.appending(path: ".vintide-launcher-mouse-v1")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        for launcher in launchers {
            let key = "HKCU\\Software\\Wine\\AppDefaults\\\(launcher)\\X11 Driver"
            let value = [key, "/v", "GrabPointer"]
            // Respect any explicit setting already present in this space.
            if (try? await run(["reg", "query"] + value)) == nil {
                _ = try await run(["reg", "add"] + value + ["/t", "REG_SZ", "/d", "N", "/f"])
            }
        }
        try Data().write(to: marker, options: .atomic)
    }
}

// Steam stays alive between games. Watch Wine GUI process exits,
// independent of the lifetime of the command that opened the launcher.
@MainActor
final class MouseMonitor: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(finished),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    private func isWine(_ app: NSRunningApplication) -> Bool {
        guard let executable = app.executableURL?.standardizedFileURL.path else { return false }
        let configured = UserDefaults.standard.string(forKey: "winePath") ?? ""
        return executable == GraphicsStore.executable.path || executable == configured ||
            Engine.allCases.contains { $0.path == executable } || Alloy.installed.contains { $0.path == executable }
    }

    private func isLauncher(_ app: NSRunningApplication) -> Bool {
        var name = [CChar](repeating: 0, count: 1024)
        guard proc_name(app.processIdentifier, &name, UInt32(name.count)) > 0 else { return false }
        return MouseRecovery.launchers.contains(String(cString: name).lowercased())
    }

    @objc private func finished(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              isWine(app) else { return }
        // Let macOS finish switching windows. Never disturb another active game.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) {
            guard let front = NSWorkspace.shared.frontmostApplication,
                  front == NSRunningApplication.current || front.bundleIdentifier == "com.apple.finder" ||
                    (self.isWine(front) && self.isLauncher(front))
            else { return }
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }
}
